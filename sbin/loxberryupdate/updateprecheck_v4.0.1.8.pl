#!/usr/bin/perl

use strict;
use warnings;
use File::Temp qw(tempfile);
use LoxBerry::System ();
use LoxBerry::Update;

init();

# The updater reads the running system's exclusions before the new ones are copied.
# Keep both halves of a theme out of rsync so the update script can install them together.
my $directory = $LoxBerry::System::lbsconfigdir;
my $path = "$directory/update-exclude.system";
my $rule = '/config/system/themes/*.json';

die "Unsafe rsync exclusions file: $path" if -l $path || !-f $path;
open(my $input, '<', $path) or die "Cannot open $path: $!";
my @metadata = stat($input);
my @rules = <$input>;
close($input) or die "Cannot close $path: $!";
exit 0 if grep { /\A\Q$rule\E\r?\n?\z/ } @rules;

my ($output, $temporary) = tempfile('.update-exclude-XXXXXXXX', DIR => $directory, UNLINK => 1);
print {$output} @rules or die "Cannot copy rsync exclusions: $!";
print {$output} "\n" or die "Cannot write rsync exclusions: $!";
print {$output} "$rule\n" or die "Cannot write Studio exclusion: $!";
close($output) or die "Cannot close temporary rsync exclusions: $!";
chown($metadata[4], $metadata[5], $temporary) or die "Cannot preserve owner of rsync exclusions: $!";
chmod($metadata[2] & 0777, $temporary) or die "Cannot preserve permissions of rsync exclusions: $!";
rename($temporary, $path) or die "Cannot publish rsync exclusions: $!";

LOGINF "Preserving installed Studio theme metadata during rsync.";
exit 0;
