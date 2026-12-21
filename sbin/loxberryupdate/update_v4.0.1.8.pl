#!/usr/bin/perl

# Input parameters from loxberryupdate.pl:
# 	release: the final version update is going to (not the version of the script)
#   logfilename: The filename of LoxBerry::Log where the script can append
#   updatedir: The directory where the update resides
#   cron: If 1, the update was triggered automatically by cron

use LoxBerry::Update;
use LoxBerry::System;
use LoxBerry::JSON;

init();

# The normal update preserves user data. Install the bundled starter themes
# only when neither half of the destination pair already exists.
seed_studio_themes();
# Fonts, icons and wallpaper shipped for these themes (/data/ is not synchronized).
copy_to_loxberry('/data/system/themes/assets', 'loxberry');

sub seed_studio_themes {
    return if !defined $updatedir || !-d $updatedir;
    require File::Copy;
    require File::Temp;
    my ($uid, $gid) = (getpwnam('loxberry'))[2, 3];
    if (!defined $uid || !defined $gid) {
        LOGWARN "Skipping Studio starter themes: user loxberry is missing.";
        return;
    }
    my @dirs = qw(config/system/themes data/system/themes);
    for my $relative (@dirs) {
        my $dir = "$lbhomedir/$relative";
        if (-l $dir) { LOGWARN "Skipping Studio starter themes: unsafe directory $dir."; return; }
        if (!-d $dir) {
            if (!mkdir($dir, 0755) || !chown($uid, $gid, $dir)) {
                LOGWARN "Cannot prepare Studio theme directory $dir: $!";
                return;
            }
        }
    }
    for my $id (qw(classic-mac horror liquid-glass user-hellgruen user-rose)) {
        my @relative = ("$dirs[0]/$id.json", "$dirs[1]/theme-$id.css");
        my @targets = map { "$lbhomedir/$_" } @relative;
        next if grep { -e $_ || -l $_ } @targets;
        next if grep { !-f "$updatedir/$_" || -l "$updatedir/$_" } @relative;
        my (@temp, @published);
        my $ok = eval {
            for my $i (0, 1) {
                my ($fh, $file) = File::Temp::tempfile('.studio-seed-XXXXXXXX', DIR => "$lbhomedir/$dirs[$i]", UNLINK => 0);
                push @temp, $file;
                close($fh) or die "Cannot close temporary file: $!";
                File::Copy::copy("$updatedir/$relative[$i]", $file) or die "Cannot copy starter theme: $!";
                chown($uid, $gid, $file) or die "Cannot set theme ownership: $!";
                chmod($i == 0 ? 0600 : 0644, $file) or die "Cannot set theme permissions: $!";
            }
            for my $i (1, 0) {
                link($temp[$i], $targets[$i]) or die "Cannot publish starter theme: $!";
                push @published, $targets[$i];
            }
            1;
        };
        if (!$ok) {
            my $error = $@;
            unlink @published;
            LOGWARN "Could not install Studio starter theme $id: $error";
        }
        unlink @temp;
    }
}

# apache2ctl lives in sbin - not every caller has it in PATH
$ENV{PATH} = '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin';

# ---------------------------------------------------------------------------
# PHP upload limits for the web interface (#1619)
#
# PHP's defaults from php.ini-production (upload_max_filesize 2M, post_max_size
# 8M) applied - larger uploads of plugins arrived empty. system/php/
# loxberry-apache.ini (linked as conf.d/20-loxberry-apache.ini, read after
# php.ini) now sets 64M / 72M. system/ is excluded from rsync, so the file is
# copied explicitly. mod_php reads its ini files only when Apache (re)loads.
# ---------------------------------------------------------------------------
LOGINF "Raising the PHP upload limits of the web interface (upload_max_filesize 64M, post_max_size 72M)...";
copy_to_loxberry('/system/php/loxberry-apache.ini');

if ( system("systemctl is-active --quiet apache2.service") != 0 ) {
	LOGINF "Apache is not running - the new limits apply with its next start.";
} else {
	my ($cexitcode) = execute( command => "apache2ctl configtest 2>&1", log => $log );
	if ( $cexitcode != 0 ) {
		LOGWARN "Apache configtest failed - Apache is not reloaded, the new limits apply after its next restart.";
	} else {
		# A graceful reload does not cut off the request of an update started from the WebUI
		execute( command => "systemctl reload apache2.service", log => $log, ignoreerrors => 1 );
		sleep(2);
		if ( system("systemctl is-active --quiet apache2.service") == 0 ) {
			LOGOK "Apache reloaded - the new PHP upload limits are active.";
		} else {
			LOGERR "Apache is not running after the reload - starting it again...";
			execute( command => "systemctl restart apache2.service", log => $log, ignoreerrors => 1 );
			$errors++;
		}
	}
}

# ---------------------------------------------------------------------------
# Apache status pages readable through the Remote Support tunnel (#1651)
#
# Same cause as the password bypass fixed in 4.0.1.7.1: "Require local" also
# matches when client and server address are the same, and cloudflared
# connects to the LAN address of the LoxBerry itself. /server-status (with
# ExtendedStatus On) was readable through the tunnel without a password.
# Only the loopback addresses may read it now. server-info and ldap-status
# are not enabled by default but get the same change. system/ is excluded
# from rsync, so the files are edited in place.
#
# Apache must never be left in a worse state: every port is checked before and
# after the reload, and the previous files are restored if anything got worse.
# ---------------------------------------------------------------------------
LOGINF "Restricting the Apache status pages to the LoxBerry itself (Remote Support)...";
$errors += fix_apache_status_confs(
	map { "$lbhomedir/system/apache2/mods-available/$_" } qw( status.conf info.conf ldap.conf )
);

# ---------------------------------------------------------------------------
# Backup schedule "every n weeks" saved before 4.0.0.15 (#1594)
#
# Up to 4.0.0.14 ajax-backup.cgi put a shell test in front of the command in
# /etc/cron.d/lbclonesd. It never worked (an unescaped % ends a crontab
# command, bash syntax under dash), and the fix for #1543 only applies when
# the schedule is saved again - old schedules kept never running. Remove the
# test from the line and take its anchor date (--date=YYYYMMDD) as
# Schedule.Since, so the schedule keeps its rhythm instead of running weekly.
# ---------------------------------------------------------------------------
LOGINF "Checking the backup schedule for the old 'every n weeks' crontab line...";
{
	my $cronfile = '/etc/cron.d/lbclonesd';
	my @lines;
	if ( open( my $in, '<', $cronfile ) ) {
		@lines = <$in>;
		close($in);
	}
	my $anchor;
	my $changed = 0;
	foreach (@lines) {
		next if ( !/clone_sd_cron\.pl/ or !/\[\[/ );
		($anchor) = /--date=(\d{8})/ if ( !$anchor );
		$changed++ if ( s/\bloxberry\s+\[\[.*?\]\]\s*&&\s*/loxberry / );
	}
	if ( !$changed ) {
		LOGOK "No old backup schedule found - nothing to do.";
	} elsif ( open( my $out, '>', $cronfile ) ) {
		print $out @lines;
		close($out);
		LOGOK "Old shell test removed from $cronfile - the scheduled backup runs again.";
		if ($anchor) {
			my $since = substr( $anchor, 0, 4 ) . '-' . substr( $anchor, 4, 2 ) . '-' . substr( $anchor, 6, 2 );
			my $sobj = LoxBerry::JSON->new();
			my $scfg = $sobj->open( filename => "$lbsconfigdir/general.json", lockexclusive => 1 );
			if ( $scfg and !$scfg->{Backup}->{Schedule}->{Since} ) {
				$scfg->{Backup}->{Schedule}->{Since} = $since;
				$sobj->write();
				LOGOK "Backup schedule anchor date set to $since.";
			}
			undef $sobj;
		}
	} else {
		LOGERR "Could not write $cronfile: $! - please save the backup schedule again in the web interface.";
		$errors++;
	}
}

# ---------------------------------------------------------------------------
# Keep the /dev/shm files of user loxberry (#1608)
#
# loxberry is a normal user for logind (uid >= 1000). With RemoveIPC=yes
# (systemd default) logind deletes all files of loxberry in /dev/shm when its
# last login session ends. During boot that happens when the short su session
# for createconfig.pl has ended and the daemons have not started yet - files
# that cron.reboot scripts of plugins had created by then were lost. The
# setting matters at boot, so logind is not restarted now: it applies from the
# next boot on. The installers write the same file.
# ---------------------------------------------------------------------------
LOGINF "Setting RemoveIPC=no for systemd-logind, so files of user loxberry in /dev/shm are kept...";
{
	my $dropindir = '/etc/systemd/logind.conf.d';
	my $dropin    = "$dropindir/50-loxberry.conf";
	my $content   = "# Installed by LoxBerry - keep /dev/shm files of user loxberry (#1608)\n[Login]\nRemoveIPC=no\n";
	mkdir $dropindir if ( !-d $dropindir );
	my $fh;
	if ( open( $fh, '>', $dropin ) ) {
		print $fh $content;
		close($fh);
		chmod 0644, $dropin;
		LOGOK "$dropin written - active after the next reboot.";
	} else {
		LOGWARN "Could not write $dropin: $! - files of user loxberry in /dev/shm may still be removed during boot.";
	}
}

# ---------------------------------------------------------------------------
# Watchdog: the Logging setting also controls the daemon's verbosity (#1596)
#
# The installers and update_v1.4 always started the watchdog daemon with -v
# (/etc/default/watchdog). It writes status lines every few seconds to
# log/system/watchdog.log on the SD card, whatever the Logging setting says.
# services_watchdog.cgi now switches -v with the setting; apply the stored
# setting once. sbin/serviceshelper is already updated by the rsync.
# ---------------------------------------------------------------------------
if ( -e "/etc/default/watchdog" ) {
	LOGINF "Applying the Watchdog logging setting to the verbosity of the watchdog daemon...";
	my $wdcfg = LoxBerry::JSON->new()->open( filename => "$lbsconfigdir/general.json", readonly => 1 );
	my $wdlogging = ( $wdcfg && $wdcfg->{Watchdog} && is_enabled( $wdcfg->{Watchdog}->{Logging} ) ) ? 1 : 0;
	my ($wdexitcode) = execute( command => "$lbhomedir/sbin/serviceshelper watchdog_logging $wdlogging", log => $log, ignoreerrors => 1 );
	if ( $wdexitcode != 0 ) {
		LOGWARN "Could not change /etc/default/watchdog (exit code $wdexitcode) - saving the Watchdog settings in the web interface does it again.";
	} elsif ( system("systemctl is-active --quiet watchdog.service") != 0 ) {
		LOGOK "Watchdog verbosity set (" . ( $wdlogging ? "on" : "off" ) . ") - the watchdog is not running, it applies with its next start.";
	} else {
		my ($wdrestartcode) = execute( command => "systemctl restart watchdog.service", log => $log, ignoreerrors => 1 );
		if ( $wdrestartcode != 0 or system("systemctl is-active --quiet watchdog.service") != 0 ) {
			# Debian's OnFailure=wd_keepalive can cancel the start job of a restart
			LOGWARN "Watchdog restart failed - starting it explicitly...";
			execute( command => "systemctl start watchdog.service", log => $log, ignoreerrors => 1 );
		}
		LOGOK "Watchdog verbosity set (" . ( $wdlogging ? "on" : "off" ) . ") and watchdog restarted.";
	}
} else {
	LOGINF "No /etc/default/watchdog - watchdog not installed, nothing to do.";
}

# ---------------------------------------------------------------------------
# Restart MQTT Gateway V2
#
# rsync replaced sbin/mqtt_gateway.py, but the running gateway keeps the old
# code until it is restarted - since 4.0.1.7 that is the firewall guard
# (d14cc1cd) and the V1 send behaviour (#1620, #1622). bootstart is the same
# way as at boot: it starts only with Gatewayautostart, so a gateway stopped
# on purpose stays stopped. Gateway V1 is not touched.
# ---------------------------------------------------------------------------
my $cfg = LoxBerry::JSON->new()->open( filename => "$lbsconfigdir/general.json", readonly => 1 );
my $gwversion = ( $cfg && $cfg->{Mqtt} ) ? ( $cfg->{Mqtt}->{Gatewayversion} // 1 ) : 1;
my $autostart = ( $cfg && $cfg->{Mqtt} ) ? ( $cfg->{Mqtt}->{Gatewayautostart} // 1 ) : 1;

if ( $gwversion ne '2' ) {
	LOGINF "MQTT Gateway V1 is active - nothing to restart.";
} elsif ( !is_enabled($autostart) ) {
	LOGINF "MQTT Gateway V2 was stopped on purpose - it stays stopped.";
} else {
	LOGINF "Restarting MQTT Gateway V2, so it runs the updated code...";
	my ($gexitcode) = execute( command => "$lbhomedir/sbin/mqtt-handler.pl action=bootstart", log => $log );
	if ( $gexitcode == 0 ) {
		LOGOK "MQTT Gateway V2 restarted.";
	} else {
		LOGWARN "Restarting MQTT Gateway V2 failed (exit code $gexitcode) - the gateway watchdog or the next reboot starts it.";
	}
}

LOGOK "Update script $0 finished." if ($errors == 0);
LOGERR "Update script $0 finished with errors." if ($errors != 0);

# End of script
exit($errors);


# Returns the number of errors (0 or 1)
sub fix_apache_status_confs
{
	my @files = @_;

	my %old;
	my %new;
	foreach my $file (@files) {
		my $content = read_conf($file);
		if ( !defined $content ) {
			LOGINF "$file not found - skipped.";
			next;
		}
		my $changed = $content;
		next if ( !( $changed =~ s/^([ \t]*)Require[ \t]+local[ \t]*(?=\r?$)/$1Require ip 127.0.0.0\/8 ::1/mgi ) );
		$old{$file} = $content;
		$new{$file} = $changed;
	}
	if ( !%new ) {
		LOGOK "The Apache status pages are not affected - nothing to do.";
		return 0;
	}

	my $active = apache_active();
	my %before = $active ? apache_ports() : ();

	my $restore = sub {
		write_conf( $_, $old{$_} ) foreach ( sort keys %old );
	};

	foreach my $file ( sort keys %new ) {
		if ( !write_conf( $file, $new{$file} ) ) {
			LOGERR "Could not write $file: $!";
			$restore->();
			return 1;
		}
		LOGINF "$file: \"Require local\" replaced by \"Require ip 127.0.0.0/8 ::1\".";
	}

	my ($cexitcode) = execute( command => "apache2ctl configtest 2>&1", log => $log );
	if ( $cexitcode != 0 ) {
		LOGERR "Apache configtest failed - restoring the status page configuration.";
		$restore->();
		return 1;
	}
	if ( !$active ) {
		LOGOK "Apache is not running - the change applies with its next start.";
		return 0;
	}

	# A graceful reload does not cut off the request of an update started from the WebUI
	execute( command => "systemctl reload apache2.service", log => $log, ignoreerrors => 1 );
	my @worse;
	for ( 1 .. 10 ) {
		sleep(1);
		my %after = apache_ports();
		@worse = grep { !$after{$_} } sort keys %before;
		push @worse, 'service' if ( !apache_active() );
		last if ( !@worse );
	}
	if (@worse) {
		LOGERR "Apache does not answer any more after the reload (@worse) - restoring the status page configuration.";
		$restore->();
		execute( command => "systemctl reload-or-restart apache2.service", log => $log, ignoreerrors => 1 );
		return 1;
	}
	LOGOK "Apache reloaded - the status pages are only readable from the LoxBerry itself now.";
	return 0;
}

sub apache_active
{
	return system("systemctl is-active --quiet apache2.service") == 0 ? 1 : 0;
}

# Ports from ports.conf that answer on the loopback address: ( "http:80" => 1, ... )
sub apache_ports
{
	my %ok;
	my $conf = read_conf("$lbhomedir/system/apache2/ports.conf") // '';
	my %ports = map { $_ => 1 } $conf =~ /^[ \t]*Listen[ \t]+(?:\S+:)?(\d+)/mgi;
	foreach my $port ( sort keys %ports ) {
		foreach my $scheme ( 'http', 'https' ) {
			my $code = qx { curl -s -k -o /dev/null -m 10 -w '%{http_code}' '$scheme://127.0.0.1:$port/' 2>/dev/null };
			# The wrong scheme for a port gives 000 or 400 and is not counted
			$ok{"$scheme:$port"} = 1 if ( $code =~ /^(2\d\d|3\d\d|401)$/ );
		}
	}
	return %ok;
}

sub read_conf
{
	my ($file) = @_;
	open( my $fh, '<', $file ) or return undef;
	local $/;
	my $content = <$fh>;
	close($fh);
	return $content;
}

sub write_conf
{
	my ( $file, $content ) = @_;
	open( my $fh, '>', $file ) or return 0;
	print $fh $content;
	return close($fh) ? 1 : 0;
}
