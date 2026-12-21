#!/usr/bin/perl
# Version: 3.0.0.4 - Theme-Wechsel mit SDK-Sperre und gepruefter Header-Erzeugung.
use strict;
use warnings;
use CGI qw/:standard/;
use Scalar::Util qw(looks_like_number);
use LoxBerry::System;
use LoxBerry::Theme qw(get_theme);

# use LoxBerry::JSON;
use JSON;
			
my $version = "3.0.0.4"; # Version of this script
			
## ABOUT %response
## The END block sends the %response as json automatically
## The default, {error} = -1, sends a 500 Internal Server Error header
## All other {error} codes send a 200 OK message, but with your set {error} code to parse in JSON
## Set $response{customresponse} = 1 to NOT send the %response as json (to send 
## your own json). The {error} = -1 rule for the header still applies!
my %response;
$response{error} = -1;
$response{message} = "Unspecified error";

my $bins = LoxBerry::System::get_binaries();

my $cgi = CGI->new;
$cgi->import_names('R');

# Prevent 'only used once' warning
$R::action if 0;
$R::value if 0;

my $action = $R::action;
my $value = $R::value;


# print STDERR "Action: $action";
# print STDERR "| Value: $value" if $value;
# print STDERR "\n";

if    ($action eq 'osupdate') { &osupdate; }
elsif ($action eq 'poweroff') { &poweroff; }
elsif ($action eq 'reboot') { &reboot; }
elsif ($action eq 'ping') { $response{message} = "pong"; $response{error} = 0; exit; }
elsif ($action eq 'lbupdate-reltype') { &lbupdate; }
elsif ($action eq 'lbupdate-installtype') { &lbupdate; }
elsif ($action eq 'lbupdate-installtime') { &lbupdate; }
elsif ($action eq 'lbupdate-runcheck') { &lbupdate; }
elsif ($action eq 'lbupdate-runinstall') {  &lbupdate; }
elsif ($action eq 'lbupdate-updateself') {  &lbupdate; }
elsif ($action eq 'lbupdate-resetver') { change_generaljson("Base->Version", $value) if ($value); }
elsif ($action eq 'lbupdate-setmaxversion') { change_generaljson("Update->max_version", $value) ; }
elsif ($action eq 'plugin-loglevel') { plugindb_update('loglevel', $R::pluginmd5, $R::value); }
elsif ($action eq 'plugin-autoupdate') { plugindb_update('autoupdate', $R::pluginmd5, $R::value) if ($R::value); }
elsif ($action eq 'testenvironment') {  &testenvironment; }
elsif ($action eq 'changelanguage') { change_generaljson("Base->Lang", $value);}
elsif ($action eq 'changecountry') { change_generaljson("Base->Country", $value);}
elsif ($action eq 'listthemes') {
	# Activation uses registry selectability; Studio editing restrictions are separate.
	$response{themes} = [ map { { id => $_->{id}, name => $_->{name} } }
		grep { $_->{type} eq 'user' && $_->{selectable} && (!exists($_->{show_in_myloxberry}) || $_->{show_in_myloxberry}) } LoxBerry::Theme::list_themes() ];
	$response{error} = 0;
	$response{message} = 'OK';
}
elsif ($action eq 'changetheme') {
	my $origin = $ENV{HTTP_ORIGIN};
	my ($origin_host) = defined($origin) ? ($origin =~ m{\Ahttps?://([^/]+)\z}i) : ();
	if (($ENV{REQUEST_METHOD} // '') ne 'POST'
			|| ($ENV{HTTP_X_LOXBERRY_STUDIO} // '') ne '1'
			|| ($ENV{HTTP_SEC_FETCH_SITE} // '') eq 'cross-site'
			|| (defined($origin) && (!defined($origin_host) || lc($origin_host) ne lc($ENV{HTTP_HOST} // '')))) {
		$response{error} = 1;
		$response{message} = 'Invalid theme change request.';
		exit;
	}
	my $theme = get_theme($value);
	if (!$theme || !$theme->{selectable}) {
		theme_change_error('The selected theme is unavailable. Check that its CSS file is installed.');
	} else {
		my $saved = eval {
			require LoxBerry::System::General;
			my $json = LoxBerry::System::General->new();
			my $cfg = $json->open(lockexclusive => 1, locktimeout => 5) or die "Cannot lock general.json";
			die "Invalid general.json structure" if ref($cfg) ne 'HASH' || ref($cfg->{Base}) ne 'HASH' || ref($cfg->{Base}{Theme});
			if (($cfg->{Base}{Theme} // '') ne $theme->{id}) {
				$cfg->{Base}{Theme} = $theme->{id};
				$json->write() or die "Cannot write general.json";
			}
			1;
		};
		if (!$saved) {
			warn "Theme activation: $@";
			theme_change_error('Could not save the selected theme. Check the system configuration permissions.');
		} else {
			# Erst nach Freigabe der SDK-Sperre die gemeinsamen JQM-Header erneuern.
			my $generated = eval { LoxBerry::Theme::regenerate_legacy_headers(); 1; };
			if (!$generated) {
				warn "Theme header generation: $@";
				theme_change_error('The theme was saved, but legacy headers could not be regenerated.');
				# Die Auswahl ist gespeichert: Frontend neu laden und SDK-Warnung anzeigen.
				$response{error} = 0;
				$response{warning} = 'legacy_headers';
			} else {
				$response{error} = 0;
				$response{message} = 'OK';
			}
		}
	}
}
elsif ($action eq 'plugininstall-status') { plugininstall_status(); }
elsif ($action eq 'pluginsupdate-check') { pluginsupdate_check(); }
elsif ($action eq 'recreate-generalcfg') { recreate_generalcfg(); }

else   { 
	$response{error} = 1; 
	$response{message} = "<red>Action not supported.</red>"
}

exit;

################################
# Debian/PHP updates (sbin/osupdate.pl)
################################
sub osupdate
{
	my $interval = $cgi->param('interval') // '';
	my $type = $cgi->param('type') // '';
	my $reboot = $cgi->param('reboot') // '';

	if ($interval !~ /^(0|1|7|30)$/ || $type !~ /^(security|all)$/ || $reboot !~ /^(true|false)$/) {
		$response{message} = "<red>Value not supported.</red>";
		$response{error} = 1;
		return();
	}

	# change_generaljson() deletes keys with a false value like "0"
	require LoxBerry::System::General;
	my $jsonobj = LoxBerry::System::General->new();
	my $cfg = $jsonobj->open() or return;
	$cfg->{Osupdate}->{Interval} = $interval;
	$cfg->{Osupdate}->{Type} = $type;
	$cfg->{Osupdate}->{Reboot} = $reboot;
	$jsonobj->write();
	$response{error} = 0;
	$response{message} = "OK";
}

############################################
# lbupdate
############################################
sub lbupdate
{
	# print STDERR "ajax-config-handler: lbupdate\n";
	
	if ($action eq 'lbupdate-runcheck') {
		my $output = qx { sudo $lbhomedir/sbin/loxberryupdatecheck.pl output=json };
		$response{error} = 0;
		$response{customresponse} = 1;
		$response{output} = $output;
		exit(0);
		
	}
	
	if ($action eq 'lbupdate-runinstall') {
		my $output = qx {sudo $lbhomedir/sbin/loxberryupdatecheck.pl output=json update=1};
		$response{error} = 0;
		$response{customresponse} = 1;
		$response{output} = $output;
		exit(0);
	}
	
	
	if ($action eq 'lbupdate-reltype') {
		if ($value eq 'release' || $value eq 'prerelease' || $value eq 'latest') { 
			change_generaljson('Update->Releasetype', $value);
			$response{error} = 0;
			$response{message} = "Changed release type to $value";
		}
	return;
	}

	if ($action eq 'lbupdate-installtype') {
		unlink "$lbhomedir/system/cron/cron.daily/loxberryupdate_cron" if (-e "$lbhomedir/system/cron/cron.daily/loxberryupdate_cron");
		unlink "$lbhomedir/system/cron/cron.weekly/loxberryupdate_cron" if (-e "$lbhomedir/system/cron/cron.weekly/loxberryupdate_cron");
		unlink "$lbhomedir/system/cron/cron.monthly/loxberryupdate_cron" if (-e "$lbhomedir/system/cron/cron.monthly/loxberryupdate_cron");
		if ($value eq 'notify' || $value eq 'install') {
			if ($R::installtime eq '1') {
				symlink "$lbssbindir/loxberryupdate_cron.sh", "$lbhomedir/system/cron/cron.daily/loxberryupdate_cron" or print STDERR "Error linking $lbhomedir/system/cron/cron.daily/loxberryupdate_cron";
			} elsif ($R::installtime eq '7') {
				symlink "$lbssbindir/loxberryupdate_cron.sh", "$lbhomedir/system/cron/cron.weekly/loxberryupdate_cron" or print STDERR "Error linking $lbhomedir/system/cron/cron.weekly/loxberryupdate_cron";
			} elsif ($R::installtime eq '30') {
				symlink "$lbssbindir/loxberryupdate_cron.sh", "$lbhomedir/system/cron/cron.monthly/loxberryupdate_cron" or print STDERR "Error linking $lbhomedir/system/cron/cron.monthly/loxberryupdate_cron";
			}
		}
		if ($value eq 'disable' || $value eq 'notify' || $value eq 'install') { 
			my $ret = change_generaljson('Update->Installtype', $value);
			if (!$ret) {
				$response{error} = 1;
				$response{message} = "Error changing lbupdate-installtype";
			} else {
				$response{error} = 0;
				$response{message} = "lbupdate-installtype changed to $value";
			}
		}
	return;
	}

	if ($action eq 'lbupdate-installtime') { 
		unlink "$lbhomedir/system/cron/cron.daily/loxberryupdate_cron" if (-e "$lbhomedir/system/cron/cron.daily/loxberryupdate_cron");
		unlink "$lbhomedir/system/cron/cron.weekly/loxberryupdate_cron" if (-e "$lbhomedir/system/cron/cron.weekly/loxberryupdate_cron");
		unlink "$lbhomedir/system/cron/cron.monthly/loxberryupdate_cron" if (-e "$lbhomedir/system/cron/cron.monthly/loxberryupdate_cron");
		if (($value eq '1' || $value eq '7' || $value eq '30') && ($R::installtype eq 'install' || $R::installtype eq 'notify')) {	
			if ($value eq '1') {
				symlink "$lbssbindir/loxberryupdate_cron.sh", "$lbhomedir/system/cron/cron.daily/loxberryupdate_cron" or print STDERR "Error linking $lbhomedir/system/cron/cron.daily/loxberryupdate_cron";
			} elsif ($value eq '7') {
				symlink "$lbssbindir/loxberryupdate_cron.sh", "$lbhomedir/system/cron/cron.weekly/loxberryupdate_cron" or print STDERR "Error linking $lbhomedir/system/cron/cron.weekly/loxberryupdate_cron";
			} elsif ($value eq '30') {
				symlink "$lbssbindir/loxberryupdate_cron.sh", "$lbhomedir/system/cron/cron.monthly/loxberryupdate_cron" or print STDERR "Error linking $lbhomedir/system/cron/cron.monthly/loxberryupdate_cron";
			}
			my $ret = change_generaljson('Update->Interval', $value);
			if (!$ret) {
				$response{error} = 1;
				$response{message} = "Error changing lbupdate-installtime";
			} else {
				$response{error} = 0;
				$response{message} = "lbupdate-installtime changed to $value";
			}
		}
	return;
	}

	if ($action eq 'lbupdate-updateself') {
		my $output = qx { sudo $lbhomedir/sbin/loxberryupdatecheck.pl querytype=updateself};
		my $ret = $? >> 8;
		if($ret != 0) {
			require LoxBerry::Web;
			$response{error} = 1;
			$response{logfile_button_html} = LoxBerry::Web::logfile_button_html( PACKAGE => 'LoxBerry Update', NAME => 'check' );
		} else {
			$response{error} = 0;
		}	
		$response{customresponse} = 0;
		$response{output} = $output;

		return;
	}




}

############################################
# poweroff
############################################
sub poweroff
{
	# print STDERR "ajax-config-handler: ajax poweroff - Forking poweroff\n";
	# LOGINF "Forking poweroff ...";
	$response{error} = 0;
	$response{message} = "ajax-config-handler: Executing poweroff forked...";
		
	my $pid = fork();
	if (not defined $pid) {
		$response{error} = 1;
		$response{message} = "ajax-config-handler: Cannot fork poweroff.";
		print STDERR $response{message};
		# LOGCRIT "Cannot fork poweroff.";
	} 
	if (not $pid) {	
		# LOGINF "Executing poweroff forked...";
		print STDERR $response{message};
		
		exec("$lbhomedir/sbin/sleeper.sh sudo $bins->{POWEROFF} </dev/null >/dev/null 2>&1 &");
		exit(0);
	}
	exit(0);
}

############################################
# reboot
############################################
sub reboot
{
	# print STDERR "ajax-config-handler: ajax reboot\n";
	# LOGINF "Forking reboot ...";
	$response{error} = 0;
	$response{message} = "ajax-config-handler: Executing reboot forked...";
		
	my $pid = fork();
	if (not defined $pid) {
		# LOGCRIT "Cannot fork reboot.";
		$response{error} = 1;
		$response{message} = "ajax-config-handler: Cannot fork reboot.";
		print STDERR $response{message};
	}
	if (not $pid) {
		# LOGINF "Executing reboot forked...";
		print STDERR $response{message};
		exec("$lbhomedir/sbin/sleeper.sh sudo $bins->{REBOOT} </dev/null >/dev/null 2>&1 &");
		exit(0);
	}
	exit(0);
}

###################################################################
# Change Plugin log and Update settings
###################################################################
sub plugindb_update
{
	my ($action, $md5, $value) = @_;
	require LoxBerry::System::PluginDB;
	my $plugin = LoxBerry::System::PluginDB->plugin( md5 => $md5 );
	if(!$plugin) {
		$response{error} = 1;
		$response{message} = "plugindatabase: Plugin not found";
		return;
	}
	if ($action eq 'autoupdate') {
		$plugin->{autoupdate} = $value;
	}
	elsif ($action eq 'loglevel') {
		$plugin->{loglevel} = $value;
	}
	$plugin->save();
	$response{error} = 0;
	$response{message} = "plugindatabase: $action updated";
}

############################################
# pluginsupdate_check
############################################
sub pluginsupdate_check
{
	# print STDERR "ajax-config-handler: ajax pluginsupdate_check\n";
	# LOGINF "Forking reboot ...";
	qx($lbhomedir/sbin/pluginsupdate.pl --checkonly >/dev/null 2>&1);
	if ($? ne 0) {
		$response{error} = -1;
		$response{message} = "Could not check plugin update status";
		exit (1);
	}
	
	$response{error} = 0;
	$response{message} = "Pluginsupdate checked successfully.";
	exit;
}

###################################################################
# test environment variables
###################################################################
sub testenvironment
{
# Script to test environment variables inside of the webserver and system() call

print "<h2>TEST 1 with system()</h2>";
print "ajax-config-handler: TESTENVIRONMENT (lbhomedir is $lbhomedir)<br>";
system("sudo $lbhomedir/sbin/testenvironment.pl");
print "ajax-config-handler: Finished.<br>";

print "<h2>TEST 2 with qx{}</h2>";
print "ajax-config-handler: TESTENVIRONMENT (lbhomedir is $lbhomedir)<br>";
my $output = qx{sudo $lbhomedir/sbin/testenvironment.pl};
print $output;
print "ajax-config-handler: Finished.<br>";

}

sub plugininstall_status
{
	# print STDERR "plugininstall-status: $R::value\n";
	# Quick safety check
	if (index($R::value, '/') ne -1) {
		$response{error} = -1;
		$response{message} = "Invalid request";
		exit;
	}
	# The CGI owns download/handoff state; installer status is used after it exits.
	my $statusfile = "/tmp/$R::value";
	$statusfile .= ".download" if -e "$statusfile.download";
	if (! -e $statusfile) {
		$response{error} = -1;
		$response{message} = "File not found";
		exit;
	}
	my $fh;
	if (!open($fh, "<", $statusfile)) {
		$response{error} = -1;
		$response{message} = "Could not open status file: $!";
		exit;
	}
	flock($fh, 1);
	my $status = <$fh>;
	close ($fh);
	chomp $status;
	$response{error} = "0";
	$response{message} = "$status";
	exit;
}

###################################################################
# change general.cfg (internal function)
###################################################################
sub change_generalcfg
{
	print STDERR "LBDEV info: ajax-config-handler.cgi called with change_generalcfg. This is deprecated.";
	my ($key, $val) = @_;
	if (!$key) {
		return undef;
	}
	my $cfg = new Config::Simple("$lbsconfigdir/general.cfg") or return undef;

	if (!$val) {
		# Delete key
		$cfg->delete($key);
	} else {
		$cfg->param($key, $val);
	}
	$cfg->write() or return undef;
	$response{error} = 0;
	$response{message} = "OK";
	return 1;
}

###################################################################
# change general.json (internal function)
###################################################################
sub change_generaljson
{
	require LoxBerry::System::General;
	# $LoxBerry::JSON::DEBUG = 1;
	my ($key, $val) = @_;
	if (!$key) {
		return undef;
	}
	
	my $jsonobj = LoxBerry::System::General->new();
	my $cfg = $jsonobj->open() or return undef;

	my @keytree = split /->/, $key;
	my $currelem = $cfg;

	for my $elem ( 0 ... (scalar @keytree)-2 ) {
		if(! $currelem->{$keytree[$elem]}) {
			# print STDERR "Tree element $keytree[$elem] not existing -> creating\n";
			my %newtree = ();
			$currelem->{$keytree[$elem]} = \%newtree;
			$currelem = $currelem->{$keytree[$elem]};
		} else {
			$currelem = $currelem->{$keytree[$elem]};
		}
	}
	
	if (!$val) {
		# print STDERR "Deleting value\n";
		# $currelem->{$keytree[-1]} = undef;
		delete $currelem->{$keytree[-1]};
	} else {
		$currelem->{$keytree[-1]} = $val;
	}
	
	$jsonobj->write();
	$response{error} = 0;
	$response{message} = "OK";
	return 1;
}

###################################################################
# Function to force the generation of general.cfg from general.json
# Used for non-Perl languages (PHP, Bash) changing the general.json
###################################################################
sub recreate_generalcfg
{
	require LoxBerry::System::General;
	my $jsonobj = LoxBerry::System::General->new();
	my $cfg = $jsonobj->open( readonly => 1 );
	$jsonobj->_json2cfg();
	$response{error} = 0;
	$response{message} = "OK";
	return 1;
}


sub theme_change_error
{
	my ($message) = @_;
	$response{error} = 1;
	$response{message} = $message;
	$response{notified} = eval {
		LoxBerry::Theme::notify_error({
			PACKAGE => 'myloxberry', NAME => 'theme', SEVERITY => 3, MESSAGE => $message,
		});
	} ? 1 : 0;
}

END {

	if($response{error} == -1) {
		print $cgi->header(
			-type => 'application/json',
			-charset => 'utf-8',
			-status => '500 Internal Server Error',
		);	
	} else {
		print $cgi->header(
			-type => 'application/json',
			-charset => 'utf-8',
			-status => '200 OK',
		);	
	}

	if (!$response{customresponse}) {
		print encode_json(\%response);
	} else {
		print $response{output};
	}
	exit($response{error});

}
