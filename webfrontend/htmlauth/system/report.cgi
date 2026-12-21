#!/usr/bin/perl

# Problem melden: sammelt Systemdaten, Healthcheck und Logs fuer ein GitHub-Issue
# bzw. eine Discussion. Der Browser baut daraus das vorausgefuellte Formular.
# AJAX-Aktionen (POST action=...): info, logs
# Passwoerter, Tokens und Zugangsdaten werden vor der Ausgabe geschwaerzt.

##########################################################################
# Modules
##########################################################################

use LoxBerry::System;
use CGI;
use JSON;
use Encode qw(decode);
use Cwd qw(abs_path);
use File::Basename qw(basename);
use warnings;
use strict;

##########################################################################
# Variables
##########################################################################

# Ueberschreibbar fuer Tests
our @RP_SECRETFILES = (
	"$lbsconfigdir/general.json",
	"$lbsconfigdir/mail.json",
	"$lbsconfigdir/telegram.json",
);
our $RP_HEALTHFILES = [ '/dev/shm/healthcheck.json', "$lbhomedir/log/system/healthcheck.json" ];
our $RP_LOGROOT = "$lbhomedir/log/";
# Konfigurationen mit "schluessel wert" (ohne = oder :), z. B. msmtprc mit dem SMTP-Passwort
our @RP_SPACEFILES = ( "$lbhomedir/system/msmtp/msmtprc" );
# Plugin-Konfiguration komplett, in data/ nur kleine Dateien (Tokens), keine Datenarchive
our @RP_PLUGINCONFIGDIRS = ( [ "$lbhomedir/config/plugins", 262144 ], [ "$lbhomedir/data/plugins", 32768 ] );
our $RP_MAXCONFIGFILES = 800;

# Werte, die zwar unter einem Geheimnis-Schluessel stehen koennen (Standardpasswoerter),
# aber zu haeufig sind, um sie ueberall zu ersetzen. Hinter password= usw. greifen die Muster trotzdem.
our %RP_COMMONWORDS = map { $_ => 1 } qw(loxberry admin administrator root pi user guest test password passwort changeme default secret strict lax none);

# Woerter in Schluesselnamen, die einen geheimen Wert kennzeichnen (siehe rp_is_secretkey)
our %RP_SECRETWORD = map { $_ => 1 } qw(pass passwd password passphrase passcode pwd pw pin secret secrets token
	cred creds credential credentials psk apikey bearer cookie session sessionid phpsessid signature sig);
our %RP_SECRETPAIR = map { $_ => 1 } qw(apikey privatekey accesskey authkey secretkey appkey appsecret clientsecret
	licensekey encryptionkey masterkey sharedkey presharedkey authtoken);
our %RP_NOTSECRET = map { $_ => 1 } qw(bypass compass surpass trespass overpass underpass);

# Erste Pfadteile auf github.com, die kein Benutzer bzw. keine Organisation sind
our %RP_GH_RESERVED = map { $_ => 1 } qw(sponsors orgs topics settings marketplace features about apps login
	collections explore notifications pulls issues search trending users enterprise site security);

our $RP_MAXLOGS  = 5;       # Logs pro Bericht
our $RP_LOGLINES = 150;     # Zeilen pro Log (Ende der Datei)
our $RP_LOGBYTES = 65536;   # gelesener Dateischluss

our $REDACTED = '***';

our $cgi;
our %response;
our %SL;
# Seitentitel, liest LoxBerry::Web::head() aus $main::template_title
our $template_title;

main() unless caller;

##########################################################################
# Main program
##########################################################################

sub main
{
	$cgi = CGI->new;
	%response = ( error => -1, message => "Unspecified error" );

	my $action = $cgi->param('action') // '';
	if ($action ne '') {
		rp_action($action, scalar $cgi->param('keys'), scalar $cgi->param('fields'));
		jsonresponse();
	}

	form();
	exit(0);
}

sub rp_action
{
	my ($action, $keys, $fields) = @_;
	my $secrets = rp_secrets();

	# Letzte Pruefung aller Texte (auch von Hand eingegebene) direkt vor dem Oeffnen von GitHub
	if ($action eq 'redact') {
		my $in = eval { JSON->new->utf8->decode($fields // '') };
		if (ref $in ne 'HASH') {
			$response{error} = 1;
			$response{message} = "Invalid fields";
			return;
		}
		my %out;
		foreach my $k (keys %$in) {
			next if ref $in->{$k};
			$out{$k} = rp_redact($in->{$k} // '', $secrets);
		}
		%response = ( error => 0, fields => \%out );
		return;
	}

	if ($action eq 'info') {
		%response = (
			error   => 0,
			system  => rp_redact(rp_systeminfo(), $secrets),
			plugins => rp_plugins(),
			health  => rp_redact_deep(rp_health(), $secrets),
			logs    => rp_loglist(),
		);
		return;
	}
	if ($action eq 'logs') {
		my @keys = grep { /^\d+$/ } split(/,/, $keys // '');
		splice(@keys, $RP_MAXLOGS) if @keys > $RP_MAXLOGS;
		my %bykey = map { $_->{key} => $_ } @{ rp_loglist(1) };
		my @out;
		foreach my $k (@keys) {
			my $log = $bykey{$k} or next;
			my $content = rp_tail($log->{file});
			next if !defined $content;
			push @out, {
				key     => $log->{key},
				package => $log->{package},
				name    => $log->{name},
				file    => basename($log->{file}),
				content => rp_redact($content, $secrets),
			};
		}
		%response = ( error => 0, logs => \@out );
		return;
	}
	$response{error} = 1;
	$response{message} = "Unknown action";
	return;
}

##########################################################################
# Schwaerzen (fuer Tests per require ladbar)
##########################################################################

# Sammelt geheime Werte aus den Konfigurationsdateien des Core und aller Plugins:
# alle Werte, deren Schluessel nach Passwort, Zugangsdaten, Token oder API-Key klingt.
sub rp_secrets
{
	my %seen;
	foreach my $file (@RP_SPACEFILES) {
		next if !-r $file or -s $file > 262144;
		foreach my $line (split /\r?\n/, rp_chars(LoxBerry::System::read_file($file) // '')) {
			next if $line !~ /^\s*([A-Za-z_][\w.-]*)\s+(.+?)\s*$/;
			my ($k, $v) = ($1, $2);
			$v =~ s/^(["'])(.*)\1$/$2/;
			rp_collect($v, $k, \%seen);
		}
	}
	foreach my $file (@RP_SECRETFILES, rp_pluginconfigs()) {
		next if !-r $file or -s $file > 262144;
		my $raw = LoxBerry::System::read_file($file);
		next if !defined $raw;
		my $data = eval { JSON->new->utf8->relaxed->decode($raw) };    # Bytes rein, Zeichen raus
		if (ref $data) {
			rp_collect($data, undef, \%seen);
			next;
		}
		# INI/CFG/YAML/ENV: key = value bzw. key: value
		foreach my $line (split /\r?\n/, rp_chars($raw)) {
			next if $line =~ /^\s*[#;]/;
			next if $line !~ /^\s*(?:export\s+)?["']?([\w.\-\[\]]+)["']?\s*[:=]\s*(.*?)\s*$/;
			my ($k, $v) = ($1, $2);
			$v =~ s/^(["'])(.*)\1$/$2/;
			rp_collect($v, $k, \%seen);
		}
	}
	# Laengste zuerst, damit Teilstrings (Pass in Credentials) nichts Halbes stehen lassen
	return [ sort { length($b) <=> length($a) } keys %seen ];
}

sub rp_pluginconfigs
{
	my @files;
	# Eintraege: [ Verzeichnis, maximale Dateigroesse ]
	my @dirs = grep { -d $_->[0] } map { ref $_ ? $_ : [ $_, 262144 ] } @RP_PLUGINCONFIGDIRS;
	my $depth = 0;
	while (@dirs and $depth++ < 3 and @files < $RP_MAXCONFIGFILES) {
		my @next;
		foreach my $entry (@dirs) {
			my ($d, $max) = @$entry;
			opendir(my $dh, $d) or next;
			foreach my $e (readdir $dh) {
				next if $e =~ /^\./;
				my $p = "$d/$e";
				if (-d $p and !-l $p) {
					push @next, [ $p, $max ];
				} elsif ($e =~ /\.(?:json|cfg|ini|conf|ya?ml|env|txt)$/i and -f $p and -s $p <= $max) {
					push @files, $p;
					last if @files >= $RP_MAXCONFIGFILES;
				}
			}
			closedir($dh);
		}
		@dirs = @next;
	}
	return @files;
}

# Klingt der Schluesselname nach Passwort, Token, API-Key oder Zugangsdaten?
# Zerlegt in Woerter (snake_case, kebab-case, camelCase), damit "Bypass" oder "keyboard" nicht zaehlen.
sub rp_is_secretkey
{
	my ($key) = @_;
	return 0 if !defined $key;
	(my $k = $key) =~ s/([a-z0-9])([A-Z])/$1_$2/g;
	my @t = grep { $_ ne '' } split(/[^a-z0-9]+/, lc $k);
	return 1 if @t == 1 and $t[0] eq 'key';
	for my $i (0 .. $#t) {
		my $w = $t[$i];
		next if $RP_NOTSECRET{$w};
		return 1 if $RP_SECRETWORD{$w};
		return 1 if $w =~ /(?:pass|passwd|password|passphrase|pwd|secret|token|apikey|psk)$/;
		return 1 if $w =~ /^(?:password|passwd|passphrase|passcode|secret|token|apikey)/;
		return 1 if $i < $#t and $RP_SECRETPAIR{ $w . $t[$i + 1] };
	}
	return 0;
}

sub rp_collect
{
	my ($node, $key, $seen) = @_;
	if (ref $node eq 'HASH') {
		rp_collect($node->{$_}, $_, $seen) for keys %$node;
	} elsif (ref $node eq 'ARRAY') {
		rp_collect($_, $key, $seen) for @$node;
	} elsif (defined $node and !ref $node and defined $key) {
		return if !rp_is_secretkey($key);
		my $v = rp_chars("$node");
		$v =~ s/^\s+|\s+$//g;
		return if length($v) < 4;
		return if $v =~ /^(?:true|false|null|none|yes|no|on|off|enabled?|disabled?)$/i;
		return if $RP_COMMONWORDS{lc $v} or lc($v) eq lc(LoxBerry::System::lbhostname() // '');
		# Verweise auf Umgebungsvariablen und vorhandene Dateien sind keine Geheimnisse
		return if $v =~ /^(?:\$\{[A-Za-z_]\w*\}|\$[A-Z_][A-Z0-9_]*)$/;
		return if $v =~ m{^/} and -e $v;
		$seen->{$v} = 1;
		# Auch URL-kodiert (Pass vs. Pass_raw)
		my $enc = rp_urlencode($v);
		$seen->{$enc} = 1 if $enc ne $v;
	}
	return;
}

sub rp_urlencode
{
	my ($s) = @_;
	my $b = Encode::encode('UTF-8', $s);
	$b =~ s/([^A-Za-z0-9\-._~])/sprintf("%%%02X", ord($1))/ge;
	return $b;
}

# Schwaerzt bekannte Geheimnisse und typische Muster in einem Text (Zeichen-String).
sub rp_redact
{
	my ($text, $secrets) = @_;
	return $text if !defined $text;
	foreach my $s (@{ $secrets || [] }) {
		my $q = quotemeta($s);
		if (length($s) < 8 or $s =~ /^\d+$/) {
			# Kurze Werte (PINs, kurze Passwoerter) nicht mitten in anderen Woertern/Zahlen ersetzen
			$text =~ s/(?<![A-Za-z0-9])$q(?![A-Za-z0-9])/$REDACTED/g;
		} else {
			$text =~ s/$q/$REDACTED/g;
		}
	}
	# Zugangsdaten in URLs: scheme://user:pass@host (das Passwort darf / enthalten)
	$text =~ s{(\b[a-z][a-z0-9+.-]*://[^\s/:@]+):[^\s@]+@(?=[A-Za-z0-9\[])}{$1:$REDACTED\@}gi;
	# Telegram-Bot-Token, auch in .../bot<id>:<token>/sendMessage
	$text =~ s/(?<![0-9])\d{6,}:[A-Za-z0-9_-]{30,}(?![A-Za-z0-9_-])/$REDACTED/g;
	# Authorization-Header (auch klein geschrieben, HTTP/2) und Bearer-Tokens
	$text =~ s/\b((?:proxy-)?authorization["']?\s*[:=]\s*["']?)(?:(bearer|basic|token|digest|negotiate)\s+)?[^\s"']+/$1 . (defined $2 ? "$2 " : '') . $REDACTED/gie;
	$text =~ s/\b(bearer)\s+(?!\Q$REDACTED\E)[A-Za-z0-9._~+\/=-]{8,}/$1 $REDACTED/gi;
	# Query-Parameter in URLs (?appid=..., &key=...)
	$text =~ s/([?&](?:key|apikey|api_key|appid|app_key|token|access_token|refresh_token|id_token|auth|password|passwd|pass|pw|pwd|secret|client_secret|sig|signature|code|session|sid)=)[^&\s"'<>]+/$1$REDACTED/gi;
	# key=value / key: value / "key": "value" fuer typische Geheimnis-Schluessel
	my $sk = qr/(?:[A-Za-z0-9_.-]*(?:pass(?:word|wd|phrase|code)?|pwd|secret|token|api[_-]?key|private[_-]?key|access[_-]?key|auth[_-]?key|credentials?|psk)[A-Za-z0-9_.-]*|pw|cookie|session[_-]?id|phpsessid)/i;
	# Wert in Anfuehrungszeichen: komplett, auch mit Leerzeichen, Komma oder \"
	$text =~ s/(\b$sk["']?\s*[:=]\s*)"(?:[^"\\\n]|\\.)*"/$1"$REDACTED"/g;
	$text =~ s/(\b$sk["']?\s*[:=]\s*)'(?:[^'\\\n]|\\.)*'/$1'$REDACTED'/g;
	# Wert ohne Anfuehrungszeichen: bis zum Zeilenende, & oder } (Leerzeichen und Kommas gehoeren dazu)
	$text =~ s/(\b$sk\s*[:=][ \t]*)(?!["'])(?!\Q$REDACTED\E)[^\s&}][^\n&}]*/$1$REDACTED/g;
	# msmtp-Form "password geheim" am Zeilenanfang
	$text =~ s/^(\s*(?:password|passwd|user_password)[ \t]+)\S.*$/$1$REDACTED/gim;
	# Bekannte Key-Formate: Google, GitHub, AWS, JWT
	$text =~ s/\bAIza[0-9A-Za-z_-]{35}\b/$REDACTED/g;
	$text =~ s/\bgh[pousr]_[A-Za-z0-9]{30,}\b/$REDACTED/g;
	$text =~ s/\bAKIA[0-9A-Z]{16}\b/$REDACTED/g;
	$text =~ s/\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b/$REDACTED/g;
	# E-Mail-Adressen
	$text =~ s/\b[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}\b/$REDACTED\@$REDACTED/g;
	# Loxone-Cloud-DNS (enthaelt die Seriennummer des Miniservers)
	$text =~ s{(dns\.loxonecloud\.com/)[0-9A-Fa-f]{12}}{$1$REDACTED}g;
	return $text;
}

sub rp_redact_deep
{
	my ($node, $secrets) = @_;
	if (ref $node eq 'HASH') {
		return { map { $_ => rp_redact_deep($node->{$_}, $secrets) } keys %$node };
	} elsif (ref $node eq 'ARRAY') {
		return [ map { rp_redact_deep($_, $secrets) } @$node ];
	}
	return rp_redact($node, $secrets);
}

##########################################################################
# Daten sammeln
##########################################################################

sub rp_firstline
{
	my ($file) = @_;
	return '' if !-r $file;
	my $c = LoxBerry::System::read_file($file) // '';
	$c =~ s/\0//g;
	$c =~ s/\s+$//;
	($c) = split(/\n/, $c);
	return rp_chars($c // '');
}

sub rp_systeminfo
{
	my $model = rp_firstline('/proc/device-tree/model');
	if ($model eq '') {
		my $vendor = rp_firstline('/sys/class/dmi/id/sys_vendor');
		my $product = rp_firstline('/sys/class/dmi/id/product_name');
		$model = join(' ', grep { $_ ne '' } $vendor, $product);
	}
	my $kernel = qx(uname -r 2>/dev/null) // '';
	my $arch = qx(uname -m 2>/dev/null) // '';
	chomp($kernel, $arch);
	my %os = rp_osrelease();
	my %info = (
		version  => LoxBerry::System::lbversion() // '',
		debian   => rp_firstline('/etc/debian_version'),
		os       => $os{PRETTY_NAME} // '',
		kernel   => $kernel,
		arch     => $arch,
		model    => $model eq '' ? 'unknown' : $model,
		lang     => LoxBerry::System::lblanguage() // '',
	);
	return join("\n", map { "$_: $info{$_}" } qw(version model os debian kernel arch lang));
}

sub rp_osrelease
{
	my %os;
	my $c = LoxBerry::System::read_file('/etc/os-release') // '';
	foreach (split /\n/, $c) {
		$os{$1} = $2 if /^([A-Z_]+)="?(.*?)"?$/;
	}
	return %os;
}

# Plugin-Liste mit dem GitHub-Repo, sofern es sich aus den Update-Links ablesen laesst
sub rp_plugins
{
	my @list;
	foreach my $p (LoxBerry::System::get_plugins()) {
		push @list, {
			title   => rp_chars($p->{PLUGINDB_TITLE} // ''),
			folder  => $p->{PLUGINDB_FOLDER} // '',
			version => rp_chars($p->{PLUGINDB_VERSION} // ''),
			repo    => rp_github_repo($p->{PLUGINDB_RELEASECFG}, $p->{PLUGINDB_PRERELEASECFG}, $p->{PLUGINDB_PLUGIN_WEBSITE}),
		};
	}
	@list = sort { lc($a->{title}) cmp lc($b->{title}) } @list;
	return \@list;
}

sub rp_github_repo
{
	foreach my $url (@_) {
		next if !defined $url or $url eq '';
		my ($owner, $repo);
		if ($url =~ m{^https?://raw\.githubusercontent\.com/([\w.-]+)/([\w.-]+)/}i) {
			($owner, $repo) = ($1, $2);
		} elsif ($url =~ m{^https?://(?:www\.)?github\.com/([\w.-]+)/([\w.-]+?)(?:\.git)?(?:[/?#]|$)}i) {
			($owner, $repo) = ($1, $2);
		}
		next if !defined $owner or $RP_GH_RESERVED{lc $owner};
		return "$owner/$repo";
	}
	return '';
}

sub rp_health
{
	foreach my $file (@$RP_HEALTHFILES) {
		next if !-r $file;
		my $raw = LoxBerry::System::read_file($file);
		my $h = eval { JSON->new->utf8->decode($raw // '') };
		next if ref $h ne 'HASH';
		my $text = $h->{errorstrings} // '';
		$text =~ s/<[^>]*>//g;
		$text =~ s/&nbsp;/ /g;
		$text =~ s/\s+/ /g;
		$text =~ s/^\s+|\s+$//g;
		return {
			lastupdate => $h->{lastupdate} // '',
			ok         => $h->{ok} // 0,
			errors     => $h->{errors} // 0,
			warnings   => $h->{warnings} // 0,
			text       => $text,
		};
	}
	return { lastupdate => '', ok => 0, errors => 0, warnings => 0, text => '' };
}

# Neuester Log je Paket/Name. Mit $withfile auch der Dateipfad (nur serverintern).
sub rp_loglist
{
	my ($withfile) = @_;
	require LoxBerry::Log;
	my @logs = eval { LoxBerry::Log::get_logs() };
	my (%seen, @list);
	foreach my $l (sort { ($b->{LASTMODIFIEDISO} // '') cmp ($a->{LASTMODIFIEDISO} // '') } @logs) {
		next if !$l->{FILENAME} or !-f $l->{FILENAME};
		my $id = ($l->{PACKAGE} // '') . "\0" . ($l->{NAME} // '');
		next if $seen{$id}++;
		my %e = (
			key      => $l->{KEY},
			package  => rp_chars($l->{PACKAGE} // ''),
			name     => rp_chars($l->{NAME} // ''),
			title    => rp_chars($l->{PLUGINTITLE} // ''),
			modified => $l->{LASTMODIFIEDSTR} // '',
			status   => (defined $l->{STATUS} && $l->{STATUS} ne '') ? int($l->{STATUS}) : undef,
		);
		$e{file} = $l->{FILENAME} if $withfile;
		push @list, \%e;
		last if @list >= 60;
	}
	return \@list;
}

# Ende einer Logdatei, nur innerhalb von $LBHOMEDIR/log
sub rp_tail
{
	my ($file) = @_;
	my $real = abs_path($file);
	my $root = abs_path($RP_LOGROOT) // $RP_LOGROOT;
	my $tmpfsroot = abs_path("$RP_LOGROOT/system_tmpfs") // '';
	return undef if !$real or !-f $real;
	my $inside = index($real, "$root/") == 0 || ($tmpfsroot ne '' && index($real, "$tmpfsroot/") == 0);
	return undef if !$inside;

	open(my $fh, '<:raw', $real) or return undef;
	my $size = -s $fh;
	my $start = $size > $RP_LOGBYTES ? $size - $RP_LOGBYTES : 0;
	seek($fh, $start, 0);
	local $/;
	my $data = <$fh> // '';
	close($fh);
	my @lines = split(/\r?\n/, $data);
	shift @lines if $start > 0;    # angeschnittene erste Zeile
	splice(@lines, 0, @lines - $RP_LOGLINES) if @lines > $RP_LOGLINES;
	my $text = rp_chars(join("\n", @lines));
	# HTML-Reste aus Logs (z. B. <br>) entfernen, Loglevel-Tags wie <INFO> bleiben
	$text =~ s{<br\s*/?>}{}gi;
	return $text;
}

# UTF-8-Bytes in Zeichen wandeln (ungueltige Bytes werden ersetzt)
sub rp_chars
{
	my ($s) = @_;
	return $s if !defined $s or utf8::is_utf8($s);
	return decode('UTF-8', $s, Encode::FB_DEFAULT);
}

##########################################################################
# Ausgabe
##########################################################################

sub jsonresponse
{
	my $status = $response{error} == -1 ? '500 Internal Server Error' : '200 OK';
	print $cgi->header(-type => 'application/json', -charset => 'utf-8', -status => $status, -cache_control => 'no-store');
	print JSON->new->utf8->encode(\%response);
	exit(0);
}

sub form
{
	no warnings 'once';
	require LoxBerry::Web;

	my $helptemplate = "help_report.html";
	my $helplink = "https://wiki.loxberry.de/";

	my $maintemplate = HTML::Template->new(
		filename => "$lbstemplatedir/report.html",
		global_vars => 1,
		loop_context_vars => 1,
		die_on_bad_params => 0,
		%LoxBerry::Web::htmltemplate_options,
	);

	%SL = LoxBerry::System::readlanguage($maintemplate);

	$template_title = $SL{'COMMON.LOXBERRY_MAIN_TITLE'} . ": " . $SL{'REPORT.WIDGETLABEL'};
	LoxBerry::Web::head();
	LoxBerry::Web::pagestart($template_title, $helplink, $helptemplate);
	print $maintemplate->output();
	LoxBerry::Web::pageend();
	LoxBerry::Web::foot();
	return;
}

1;
