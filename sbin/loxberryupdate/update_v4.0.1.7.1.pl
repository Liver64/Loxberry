#!/usr/bin/perl

# Input parameters from loxberryupdate.pl:
# 	release: the final version update is going to (not the version of the script)
#   logfilename: The filename of LoxBerry::Log where the script can append
#   updatedir: The directory where the update resides
#   cron: If 1, the update was triggered automatically by cron

use LoxBerry::Update;
use LoxBerry::System;

init();

# apache2ctl lives in sbin - not every caller has it in PATH
$ENV{PATH} = '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin';

# ---------------------------------------------------------------------------
# Web terminal: ask for the password again when opened via Remote Support
#
# "Require local" (since 4.0.1.0) also matches when client and server address
# are the same. cloudflared connects to the LAN address of the LoxBerry itself,
# so every visitor of the Remote Support tunnel passed without a password.
# Only the loopback addresses are exempt now. webfrontend/htmlauth/.htaccess
# has the same change and comes with the rsync; system/ is excluded from it,
# so the line in shellinabox.conf is edited in place.
#
# Apache must never be left in a worse state: every port is checked before and
# after the reload, and the previous file is restored if anything got worse.
# ---------------------------------------------------------------------------
LOGINF "Closing the password bypass of the web terminal via Remote Support...";
$errors += fix_shellinabox_conf();

LOGOK "Update script $0 finished." if ( $errors == 0 );
LOGERR "Update script $0 finished with errors." if ( $errors != 0 );

# End of script
exit($errors);


# Returns the number of errors (0 or 1)
sub fix_shellinabox_conf
{
	my $file = "$lbhomedir/system/apache2/conf-available/shellinabox.conf";

	my $old = read_conf($file);
	if ( !defined $old ) {
		LOGWARN "Could not read $file: $! - skipped.";
		return 0;
	}
	my $new = $old;
	if ( !( $new =~ s/^([ \t]*)Require[ \t]+local[ \t]*(?=\r?$)/$1Require ip 127.0.0.0\/8 ::1/mgi ) ) {
		LOGOK "The web terminal is not affected - nothing to do.";
		return 0;
	}

	my $active = apache_active();
	my %before = $active ? apache_ports() : ();

	if ( !write_conf( $file, $new ) ) {
		LOGERR "Could not write $file: $!";
		write_conf( $file, $old );
		return 1;
	}

	my ($cexitcode) = execute( command => "apache2ctl configtest 2>&1", log => $log );
	if ( $cexitcode != 0 ) {
		LOGERR "Apache configtest failed - restoring $file.";
		write_conf( $file, $old );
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
		LOGERR "Apache does not answer any more after the reload (@worse) - restoring $file.";
		write_conf( $file, $old );
		execute( command => "systemctl reload-or-restart apache2.service", log => $log, ignoreerrors => 1 );
		return 1;
	}
	LOGOK "Apache reloaded - only the loopback addresses are exempt from the password of the web terminal now.";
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
