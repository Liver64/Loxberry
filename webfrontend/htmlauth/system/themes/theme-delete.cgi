#!/usr/bin/perl
# LoxBerry Design Studio - Version: 4.0.1.48
# Entfernt ein löschbares User-Theme aus dem Studio.
use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";
use JSON::PP ();
use ThemeStudio ();

# JSON-Anfrage einlesen.
my $data = ThemeStudio::request();
ThemeStudio::begin_action('delete', $data->{id});

# Theme sperren, Löschfreigabe und Revision prüfen und die Theme-Dateien entfernen.
eval {
    ThemeStudio::lock();
    my $theme = ThemeStudio::writable_theme($data->{id}, 1);
    if (!defined($data->{revision}) || $data->{revision} ne ThemeStudio::revision($theme)) {
        ThemeStudio::error('409 Conflict', 'themeChanged', 'Theme changed; reload the Studio');
    }
    ThemeStudio::delete_theme($theme);
    1;
} or ThemeStudio::error('500 Internal Server Error', 'deleteFailed', 'Theme deletion failed', $@);

# Das gelöschte Theme in der JSON-Antwort bestätigen.
ThemeStudio::response('200 OK', { ok => JSON::PP::true, id => $data->{id}, deleted_json => JSON::PP::true, deleted_css => JSON::PP::true });
