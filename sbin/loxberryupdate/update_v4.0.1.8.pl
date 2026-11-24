#!/usr/bin/perl
# Version: 4.0.1.8 - Move the shipped theme stylesheets into css/themes.

use strict;
use warnings;
use LoxBerry::Update;
use LoxBerry::System;

init();

our $errors = 0;

my $css_dir = "$lbhomedir/webfrontend/html/system/css";
my $theme_dir = "$css_dir/themes";
my @legacy_files = grep { -e "$css_dir/$_" || -l "$css_dir/$_" }
    map { "theme-$_.css" } qw(classic classic-lb clean-admin dark glass modern soft-rounded);

# A full release normally already synchronizes the new paths and removes the old copies.
if (@legacy_files) {
    if (-l $theme_dir || (!-d $theme_dir && !mkdir($theme_dir, 0755))) {
        LOGERR "Could not prepare the theme directory: $theme_dir";
        exit(1);
    }

    for my $file (@legacy_files) {
        my $source = "$css_dir/$file";
        my $target = "$theme_dir/$file";

        if (-l $source || !-f $source || -l $target || (-e $target && !-f $target)) {
            LOGERR "Unexpected file type while relocating $file.";
            $errors++;
            next;
        }

        # Keep the stylesheet already shipped at the new path by the current release.
        if (-f $target) {
            if (!unlink($source)) {
                LOGERR "Could not remove the old copy of $file: $!";
                $errors++;
                next;
            }
            LOGINF "Removed the old copy of $file.";
        } elsif (rename($source, $target)) {
            LOGINF "Moved $file into css/themes.";
        } else {
            LOGERR "Could not move $file into css/themes: $!";
            $errors++;
        }
    }
}

LOGOK "Theme stylesheet migration finished." if !$errors;
exit($errors);
