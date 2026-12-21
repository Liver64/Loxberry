# LoxBerry core theme registry

use strict;
use warnings;

package LoxBerry::Theme;
our $VERSION = "4.0.1.65";

use base 'Exporter';
our @EXPORT_OK = qw(
	list_themes
	get_theme
	theme_exists
	normalize_theme
	current_theme
	theme_css_path
	theme_css_url
	asset_version
	regenerate_legacy_headers
);

use JSON ();
use JSON::PP ();
use LoxBerry::System ();
use Digest::SHA ();
use Fcntl qw(:DEFAULT :flock);
use Errno qw(EAGAIN EWOULDBLOCK EINTR);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC sleep);


# Built-in core metadata is independent of writable theme configuration.
my %CORE_THEMES = (
	'classic-lb' => { id => 'classic-lb', name => 'Classic LoxBerry', type => 'core', version => '1.0.0', selectable => 1, studio => { editable => 0, deletable => 0 } },
	'clean-admin' => { id => 'clean-admin', name => 'Clean Admin (Alpha)', type => 'core', version => '1.0.0', selectable => 1, studio => { editable => 0, deletable => 0 } },
	'glass' => { id => 'glass', name => 'Glassmorphism (Alpha)', type => 'core', version => '1.0.0', selectable => 1, studio => { editable => 0, deletable => 0 } },
	'soft-rounded' => { id => 'soft-rounded', name => 'Soft & Rounded (Alpha)', type => 'core', version => '1.0.0', selectable => 1, studio => { editable => 0, deletable => 0 } },
);

sub is_core_theme { return defined($_[0]) && exists $CORE_THEMES{$_[0]} ? 1 : 0; }

# Version static assets using file metadata, matching the PHP header.
sub asset_version
{
	my ($path) = @_;
	my @stat = stat($path);
	return @stat ? "$stat[9]-$stat[7]" : '0';
}

sub _file_version
{
	my ($filepath) = @_;
	return undef if !defined $filepath || !-f $filepath;
	open(my $fh, '<', $filepath) or return undef;
	binmode($fh);
	my $sha = Digest::SHA->new(256);
	$sha->addfile($fh);
	close($fh);
	return substr($sha->hexdigest, 0, 12);
}

sub _versioned_url
{
	my ($url, $filepath) = @_;
	my $version = _file_version($filepath);
	return $url if !defined $version || $version eq '';
	return $url . ($url =~ /\?/ ? '&' : '?') . "v=$version";
}

sub _valid_theme_id
{
	my ($id) = @_;
	return 0 if !defined $id || ref($id);
	return $id =~ /\A[a-z0-9][a-z0-9-]{0,63}\z/ ? 1 : 0;
}

sub _config_root
{
	return "$LoxBerry::System::lbsconfigdir/themes";
}

sub _data_root
{
	return "$LoxBerry::System::lbsdatadir/themes";
}

# Keep registered IDs stable while using the packaged themes' plain filenames.
my %PACKAGED_THEME_IDS = map { $_ => "user-$_" } qw(classic-mac horror liquid-glass);

sub user_theme_paths
{
	my ($id) = @_;
	return if !_valid_theme_id($id) || exists $PACKAGED_THEME_IDS{$id};
	my ($stem) = $id =~ /\Auser-(.+)\z/;
	my @legacy = (_config_root() . "/$id.json", _data_root() . "/theme-$id.css");
	return @legacy if !defined $stem || !exists $PACKAGED_THEME_IDS{$stem};
	my @packaged = (_config_root() . "/$stem.json", _data_root() . "/theme-$stem.css");
	return @packaged if -f $packaged[0] && -f $packaged[1];
	return @legacy if -f $legacy[0] && -f $legacy[1];
	return @packaged;
}

sub _paths_for
{
	my ($id, $scope) = @_;
	return if !_valid_theme_id($id);
	return (undef, "$LoxBerry::System::lbshtmldir/css/themes/theme-$id.css") if $scope eq 'core';
	return user_theme_paths($id);
}

sub _scope_for_theme
{
	my ($id) = @_;
	return undef if !_valid_theme_id($id);

	# Reserved IDs never resolve to user-supplied files, even when core CSS is missing.
	if (is_core_theme($id)) {
		my (undef, $css) = _paths_for($id, 'core');
		return -f $css ? 'core' : undef;
	}
	my ($config, $css) = _paths_for($id, 'user');
	return 'user' if defined $config && -f $config && -f $css;
	return undef;
}

sub _read_config
{
	my ($path) = @_;
	return undef if !defined $path || !-f $path;

	open(my $fh, '<', $path) or return undef;
	local $/;
	my $json = <$fh>;
	close($fh);

	my $cfg;
	eval { $cfg = JSON::decode_json($json); };
	return undef if $@ || ref($cfg) ne 'HASH';
	return $cfg;
}

sub get_theme
{
	my ($id) = @_;
	return undef if !_valid_theme_id($id);

	my $scope = _scope_for_theme($id);
	return undef if !defined $scope;

	my ($config_path, $css_path) = _paths_for($id, $scope);
	my $cfg = $scope eq 'core' ? { %{$CORE_THEMES{$id}}, studio => { editable => 0, deletable => 0 } } : _read_config($config_path);
	return undef if !$cfg;
	return undef if !defined $cfg->{id} || ref($cfg->{id}) || $cfg->{id} ne $id;

	my $type = $scope eq 'core' ? 'core' : 'user';
	return undef if defined $cfg->{type} && (ref($cfg->{type}) || $cfg->{type} ne $type);
	return undef if ref($cfg->{selectable}) && !JSON::PP::is_bool($cfg->{selectable});
	return undef if ref($cfg->{name});

	# Horror is Studio-only. Classic Mac can be explicitly enabled.
	if ($type eq 'user' && ($id eq 'user-horror'
			|| ($id eq 'user-classic-mac' && !exists $cfg->{show_in_myloxberry}))) {
		$cfg->{show_in_myloxberry} = JSON::PP::false;
	}

	my $selectable = exists $cfg->{selectable} ? ($cfg->{selectable} ? 1 : 0) : 1;
	my $name = defined $cfg->{name} && $cfg->{name} ne '' ? $cfg->{name} : $id;

	return {
		%{$cfg},
		id          => $id,
		name        => $name,
		type        => $type,
		scope       => $scope,
		selectable  => $selectable,
		config_path => $config_path,
		css_path    => $css_path,
		css_url     => theme_css_url($id),
	};
}

sub theme_exists
{
	my ($id) = @_;
	return get_theme($id) ? 1 : 0;
}

sub list_themes
{
	my @themes;
	my %seen;

	for my $id (sort keys %CORE_THEMES) {
		my $theme = get_theme($id);
		push @themes, $theme if $theme;
		$seen{$id} = 1;
	}
	my $dir = _config_root();
	if (opendir(my $dh, $dir)) {
		my @files = sort grep { /\.json\z/ && -f "$dir/$_" } readdir($dh);
		closedir($dh);
		for my $file (@files) {
			(my $id = $file) =~ s/\.json\z//;
			$id = $PACKAGED_THEME_IDS{$id} // $id;
			next if $seen{$id}++;
			my $theme = get_theme($id);
			push @themes, $theme if $theme;
		}
	}

	return sort {
		($a->{type} cmp $b->{type}) ||
		(lc($a->{name}) cmp lc($b->{name})) ||
		($a->{id} cmp $b->{id})
	} @themes;
}

my %LEGACY_THEME_IDS = (classic => 'classic-lb', modern => 'soft-rounded', dark => 'glass');

sub normalize_theme
{
	my ($id) = @_;
	$id = $LEGACY_THEME_IDS{$id} // $id if defined $id && !ref($id);
	my $theme = get_theme($id);
	return $theme->{id} if $theme && $theme->{selectable};

	# Beide Renderer verwenden dieselbe feste Reihenfolge. Defekte oder gesperrte
	# Themes fallen zuerst auf Soft & Rounded zurueck, niemals auf fremde User-Themes.
	for my $fallback_id (qw(soft-rounded classic-lb clean-admin glass)) {
		my $fallback = get_theme($fallback_id);
		return $fallback->{id} if $fallback && $fallback->{selectable};
	}
	return 'classic-lb';
}

# Ein gemeinsamer, gepruefter SDK-Aufruf fuer Studio und Mein LoxBerry.
# Aufrufer muessen ihre general.json-Sperre vorher freigeben.
sub regenerate_legacy_headers
{
	my ($log) = @_;
	my $generator = "$LoxBerry::System::lbshtmlauthdir/tools/generatelegacytemplates.pl";
	die "Legacy header generator is missing: $generator" if !-f $generator;
	# Gleichzeitige Aufrufe duerfen die mehrsprachigen Header nicht vermischen.
	my $lock_path = _config_root() . '/.legacy-headers.lock';
	sysopen(my $lock, $lock_path, O_CREAT | O_RDWR, 0600)
		or die "Cannot open legacy header lock: $!";
	my $deadline = clock_gettime(CLOCK_MONOTONIC) + 5;
	while (!flock($lock, LOCK_EX | LOCK_NB)) {
		die "Cannot lock legacy headers: $!" if $! != EAGAIN && $! != EWOULDBLOCK && $! != EINTR;
		die "Legacy header generation is busy" if clock_gettime(CLOCK_MONOTONIC) >= $deadline;
		sleep(0.05);
	}
	my @command = ($^X, $generator);
	for (@command) { s/'/'"'"'/g; $_ = "'$_'"; }
	my %args = (
		command => join(' ', @command) . ' --force',
		intro => 'Regenerating legacy headers',
		ok => 'Legacy headers regenerated',
		error => 'Legacy header generation failed',
	);
	$args{log} = $log if $log;
	my ($exitcode, $output, $error) = LoxBerry::System::execute(\%args);
	die "Legacy header generator exited with " . (defined($exitcode) ? $exitcode : 'no status')
		. "\n" . ($output // '') . "\n" . ($error // '')
		if !defined($exitcode) || $exitcode != 0;
	return 1;
}

# notify_ext hat keinen definierten Erfolgswert. Stattdessen die ueber die
# oeffentliche SDK-Funktion gelesene Benachrichtigung bestaetigen.
sub notify_error
{
	my ($notification) = @_;
	require LoxBerry::Log;
	LoxBerry::Log::notify_ext($notification);
	my @stored = LoxBerry::Log::get_notifications($notification->{PACKAGE}, $notification->{NAME});
	for my $entry (@stored) {
		next if ref($entry) ne 'HASH';
		return 1 if ($entry->{SEVERITY} // '') eq $notification->{SEVERITY}
			&& ($entry->{CONTENTRAW} // '') eq $notification->{MESSAGE};
	}
	return 0;
}

sub current_theme
{
	LoxBerry::System::read_generaljson() if !defined $LoxBerry::System::lbtheme;
	my $id = normalize_theme($LoxBerry::System::lbtheme);
	return get_theme($id);
}

sub theme_css_path
{
	my ($id) = @_;
	my $scope = _scope_for_theme($id);
	return undef if !defined $scope;
	my (undef, $css_path) = _paths_for($id, $scope);
	return $css_path;
}

sub theme_css_url
{
	my ($id) = @_;
	my $scope = _scope_for_theme($id);
	return undef if !defined $scope;
	my (undef, $css_path) = _paths_for($id, $scope);
	my ($file) = $css_path =~ m{([^/]+)\z};
	my $url = $scope eq 'core' ? "/system/css/themes/$file" : "/admin/system/themes/theme-file.cgi/$file";
	return _versioned_url($url, $css_path);
}

1;
