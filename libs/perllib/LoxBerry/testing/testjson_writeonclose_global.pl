#!/usr/bin/perl
# Regression test for issue #1355:
# LoxBerry::JSON with writeonclose wrote true/false as null when the object
# lived until Perl's global destruction (e.g. a global "our" variable).
#
# Every case runs in its own perl process, because the bug only shows at
# program end. Uses the LoxBerry::JSON next to this script, not the installed one.
#
# Run: perl libs/perllib/LoxBerry/testing/testjson_writeonclose_global.pl

use strict;
use warnings;
use FindBin;
use File::Temp qw(tempdir);

my $libdir = "$FindBin::Bin/../..";
my $tmpdir = tempdir( CLEANUP => 1 );
my $file   = "$tmpdir/test.json";
my $start  = qq({"a":true,"b":false,"n":1,"sub":{"c":true}});

my $fails = 0;

sub run_child
{
	my ($code) = @_;
	open my $fh, '>', $file or die "Cannot write $file: $!";
	print $fh $start;
	close $fh;
	system( $^X, "-I$libdir", "-MLoxBerry::JSON", "-e", $code );
	my $exit = $? >> 8;
	open $fh, '<', $file or die "Cannot read $file: $!";
	local $/;
	my $content = <$fh>;
	close $fh;
	return ($content, $exit);
}

sub check
{
	my ($name, $ok, $content) = @_;
	print( ($ok ? "ok    " : "FAIL  ") . "$name\n" );
	if( !$ok ) {
		print "      file content: $content\n";
		$fails++;
	}
}

sub booleans_ok
{
	my ($content) = @_;
	return $content =~ /"a"\s*:\s*true/
		&& $content =~ /"b"\s*:\s*false/
		&& $content =~ /"c"\s*:\s*true/
		&& $content !~ /null/;
}

my ($content, $exit);

($content) = run_child( qq{our \$j = LoxBerry::JSON->new; our \$c = \$j->open(filename => "$file", writeonclose => 1); \$c->{n} = 2;} );
check( "global object: change written",        $content =~ /"n"\s*:\s*2/, $content );
check( "global object: booleans kept",         booleans_ok($content), $content );

($content) = run_child( qq{my \$j = LoxBerry::JSON->new; my \$c = \$j->open(filename => "$file", writeonclose => 1); \$c->{n} = 2;} );
check( "lexical object: change written",       $content =~ /"n"\s*:\s*2/, $content );
check( "lexical object: booleans kept",        booleans_ok($content), $content );

($content) = run_child( qq{our \$j = LoxBerry::JSON->new; our \$c = \$j->open(filename => "$file", writeonclose => 1, lockexclusive => 1); \$c->{n} = 2;} );
check( "global + lockexclusive: change written", $content =~ /"n"\s*:\s*2/, $content );
check( "global + lockexclusive: booleans kept",  booleans_ok($content), $content );

($content) = run_child( qq{our \$j = LoxBerry::JSON->new; our \$c = \$j->open(filename => "$file", writeonclose => 1); my \$x = \$c->{a};} );
# The original bug: no change at all, still true/false became null
check( "global object, unchanged: booleans kept", booleans_ok($content) && $content =~ /"n"\s*:\s*1/, $content );

($content, $exit) = run_child( qq{{ my \$j = LoxBerry::JSON->new; my \$c = \$j->open(filename => "$file", writeonclose => 1); \$c->{n} = 2; } open my \$fh, '<', "$file"; local \$/; my \$t = <\$fh>; exit( \$t =~ /"n"\\s*:\\s*2/ ? 0 : 9 );} );
check( "scope end: written immediately, not only at exit", $exit == 0, "exit=$exit" );

($content, $exit) = run_child( qq{our \$j = LoxBerry::JSON->new; our \$c = \$j->open(filename => "$file", writeonclose => 1); \$c->{n} = 2; exit 3;} );
check( "exit code of the script is kept (3)",  $exit == 3, "exit=$exit" );
check( "exit 3: booleans kept",                booleans_ok($content), $content );

print $fails ? "\n$fails test(s) FAILED\n" : "\nAll tests passed\n";
exit( $fails ? 1 : 0 );
