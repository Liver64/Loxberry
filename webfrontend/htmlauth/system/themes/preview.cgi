#!/usr/bin/perl
# LoxBerry Design Studio - Version: 4.0.1.48
# Rendert die Live-Vorschau mit dem gewählten Theme und der Studiosprache.
use strict;
use warnings;
use utf8;
use FindBin qw($Bin);
use lib "$Bin/lib";
use CGI ();
use HTML::Template;
use ThemeStudio ();
use LoxBerry::Theme ();
use LoxBerry::System ();

# GET und HEAD für die Vorschau zulassen.
my $cgi = CGI->new;
my $method = $ENV{REQUEST_METHOD} // 'GET';
if ($method ne 'GET' && $method ne 'HEAD') { ThemeStudio::error('405 Method Not Allowed', 'methodNotAllowed', 'GET or HEAD required'); }

# Das angeforderte Theme oder das aktive System-Theme laden.
my $id = scalar $cgi->param('theme');
my ($lang, $dictionary) = ThemeStudio::language();
my $theme;
if (defined($id) && $id ne '') {
    $theme = LoxBerry::Theme::get_theme($id);
    ThemeStudio::error('404 Not Found', 'themeNotFound', 'Theme is not registered') if !$theme;
} else { $theme = LoxBerry::Theme::current_theme(); }
ThemeStudio::error('404 Not Found', 'themeNotFound', 'No registered theme') if !$theme;

# Vorschauvariante prüfen und die HTML-Vorlage mit Sprachfragmenten befüllen.
my $page = scalar($cgi->param('page')) // 'preview';
ThemeStudio::error('400 Bad Request', 'invalidPage', 'Invalid preview page') if $page ne 'preview' && $page ne 'help';
my $template = HTML::Template->new(filename => "$LoxBerry::System::lbstemplatedir/themes-preview.html", die_on_bad_params => 0, utf8 => 1);
$template->param(
    DESIGN_TOKENS_VERSION => LoxBerry::Theme::asset_version("$LoxBerry::System::lbshtmldir/css/design-tokens.css"),
    MAIN_CSS_VERSION => LoxBerry::Theme::asset_version("$LoxBerry::System::lbshtmldir/css/main.css"),
    COMPONENTS_VERSION => LoxBerry::Theme::asset_version("$LoxBerry::System::lbshtmldir/css/components.css"),
    PRIMEICONS_VERSION => LoxBerry::Theme::asset_version("$LoxBerry::System::lbshtmldir/css/primeicons.css"),
    PREVIEW_CSS_VERSION => LoxBerry::Theme::asset_version("$LoxBerry::System::lbshtmldir/themes/css/preview.css"),
    PREVIEW_JS_VERSION => LoxBerry::Theme::asset_version("$LoxBerry::System::lbshtmldir/themes/js/preview.js"),
    LANGUAGE => $lang, THEME_CLASS => 'theme-' . $theme->{id}, THEME_URL => $theme->{css_url},
    THEME_CLASSES_JSON => ThemeStudio::json_script('theme-' . $theme->{id}),
);
$template->param(map { ("THEMES.$_" => $dictionary->{$_}) } keys %{$dictionary});

# UTF-8-Antwort ausgeben. HEAD liefert nur die Header.
print "Content-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n\r\n";
exit if $method eq 'HEAD';
binmode(STDOUT, ':encoding(UTF-8)');
print $template->output;
