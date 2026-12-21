#!/usr/bin/perl
# Tests fuer webfrontend/htmlauth/system/report.cgi (Schwaerzen, Repo-Erkennung, Log-Zugriff)
# Kein Netzwerk, schreibt nur in ein temporaeres Verzeichnis.
#
# Aufruf:
#   RP_CGI=/pfad/zu/report.cgi perl -I<perllib> testreport_cgi.pl
use utf8;
use strict;
use warnings;
use Test::More;
use JSON;
use Encode;
no warnings "once";
use File::Temp qw(tempdir);
use File::Path qw(make_path);

Test::More->builder->output(*STDOUT);
Test::More->builder->failure_output(*STDERR);
binmode(STDOUT, ':utf8');

my $cgi = $ENV{RP_CGI} // "$ENV{LBHOMEDIR}/webfrontend/htmlauth/system/report.cgi";
require $cgi;

my $tmp = tempdir(CLEANUP => 1);

sub writefile {
	my ($path, $content) = @_;
	open(my $fh, '>:raw', $path) or die "$path: $!";
	print $fh Encode::encode('UTF-8', $content);
	close($fh);
}

# --- Geheimnisse aus Core-Konfiguration ---
writefile("$tmp/general.json", encode_json_chars({
	Miniserver => {
		1 => { Admin => 'admin', Pass => 'p%40ss%C3%A4wort', Pass_raw => 'p@ssäwort', Credentials => 'admin:p%40ss%C3%A4wort', Credentials_raw => 'admin:p@ssäwort', Ipaddress => '192.168.30.11' },
	},
	Mqtt => { Brokeruser => 'loxberry', Brokerpass => 'mqttGeheim1', Brokerhost => 'localhost' },
	Base => { Lang => 'de' },
}));
writefile("$tmp/telegram.json", '{"BOT_TOKEN":"123456:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA","ACTIVATE_TELEGRAM":1}');
writefile("$tmp/broken.json", '{ kaputt');

# --- Plugin-Konfigurationen ---
make_path("$tmp/plugins/weather/sub");
writefile("$tmp/plugins/weather/weather.cfg", "[SERVER]\nAPIKEY=wx_ApiKey_4711\nUNITS=metric\nENABLED=true\n");
writefile("$tmp/plugins/weather/sub/cloud.json", '{"account":{"user":"me","client_secret":"cs-0815-xyz","refresh_token":"rt.ABCDEFGH"}}');
writefile("$tmp/plugins/weather/notes.yaml", "token: \"yamlToken99\"\nport: 1883\n");

@main::RP_SECRETFILES = ("$tmp/general.json", "$tmp/telegram.json", "$tmp/broken.json", "$tmp/missing.json");
@main::RP_PLUGINCONFIGDIRS = ("$tmp/plugins");
@main::RP_SPACEFILES = ();

my $secrets = rp_secrets();
my %s = map { $_ => 1 } @$secrets;

ok($s{'p@ssäwort'}, 'secret_pass_raw');
ok($s{'p%40ss%C3%A4wort'}, 'secret_pass_urlencoded');
ok($s{'admin:p@ssäwort'}, 'secret_credentials');
ok($s{'mqttGeheim1'}, 'secret_mqtt');
ok($s{'wx_ApiKey_4711'}, 'secret_plugin_ini');
ok($s{'cs-0815-xyz'}, 'secret_plugin_json_nested');
ok($s{'rt.ABCDEFGH'}, 'secret_plugin_refresh_token');
ok($s{'yamlToken99'}, 'secret_plugin_yaml');
ok(!$s{'metric'}, 'no_secret_units');
ok(!$s{'true'}, 'no_secret_bool');
ok(!$s{'loxberry'}, 'no_secret_username');
ok(!$s{'192.168.30.11'}, 'no_secret_ip');
ok(!$s{'loxberry'}, 'no_secret_common_default_password');
ok(!$s{'strict'}, 'no_secret_cookie_setting');
ok(!$s{'/opt/loxberry/data/key.pem'}, 'no_secret_path');
ok(!$s{'${INFLUX_PASS}'}, 'no_secret_envref');
ok(!grep({ length($secrets->[$_]) < length($secrets->[$_ + 1]) } 0 .. $#$secrets - 1), 'longest_first');

# --- Schwaerzen ---
sub red { rp_redact($_[0], $secrets) }

is(red('connect with p@ssäwort now'), 'connect with *** now', 'redact_known_value');
is(red('http://admin:p%40ss%C3%A4wort@192.168.30.11/dev/sps'), 'http://***@192.168.30.11/dev/sps', 'redact_credentials_in_url');
is(red('http://user:other@host/x'), 'http://user:***@host/x', 'redact_unknown_url_password');
is(red('mqtt pass mqttGeheim1'), 'mqtt pass ***', 'redact_mqtt');
is(red('<INFO> Password: hunter2xx'), '<INFO> Password: ***', 'redact_password_pattern');
is(red('{"apikey": "abcdef123"}'), '{"apikey": "***"}', 'redact_json_apikey');
is(red('api_key=zzz999&units=metric'), 'api_key=***&units=metric', 'redact_api_key_param');
is(red('GET https://api.example.com/data?lat=1&appid=0123456789abcdef&lang=de'), 'GET https://api.example.com/data?lat=1&appid=***&lang=de', 'redact_query_appid');
is(red('https://x.org/?key=secretvalue'), 'https://x.org/?key=***', 'redact_query_key');
is(red('Authorization: Bearer abcdefghijklmnop'), 'Authorization: Bearer ***', 'redact_bearer');
is(red('bot 987654321:BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB send'), 'bot *** send', 'redact_telegram_token_pattern');
is(red('key AIzaSyA1234567890abcdefghijklmnopqrstuv'), 'key ***', 'redact_google_key');
is(red('jwt eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abcdefghijklmnop'), 'jwt ***', 'redact_jwt');
is(red('mail to max.mustermann@example.com failed'), 'mail to ***@*** failed', 'redact_email');
is(red('Cloud dns.loxonecloud.com/504F94A0B1C2 ok'), 'Cloud dns.loxonecloud.com/*** ok', 'redact_cloud_serial');
is(red('refresh rt.ABCDEFGH and cs-0815-xyz'), 'refresh *** and ***', 'redact_plugin_values');
is(red('access_token=foo.bar.baz'), 'access_token=***', 'redact_access_token');
is(red('Temperatur 21.5 °C, Status OK'), 'Temperatur 21.5 °C, Status OK', 'no_false_positive_plain');
is(red('Passwort geändert'), 'Passwort geändert', 'no_false_positive_word');
is(red('log at /opt/loxberry/log/x.log'), 'log at /opt/loxberry/log/x.log', 'no_redact_loxberry_path');
is(red('admin_password = loxberry'), 'admin_password = ***', 'default_password_by_pattern');

# --- Befunde aus dem Review ---
is(red('GET https://api.telegram.org/bot123456789:AAHdqTcvCH1vGWJxfSeofSAs0K5PALDsaw/sendMessage'),
	'GET https://api.telegram.org/bot***/sendMessage', 'review_telegram_in_url');
is(red('token 123456789:AAHdqTcvCH1vGWJxfSeofSAs0K5PALDsa-/x'), 'token ***/x', 'review_telegram_trailing_dash');
is(red('password=ab,cd'), 'password=***', 'review_password_with_comma');
is(red('"password":"a\"b c"'), '"password":"***"', 'review_password_quoted_escaped');
is(red('pass: "my secret pw"'), 'pass: "***"', 'review_password_quoted_spaces');
is(red('secret_key=abcdef'), 'secret_key=***', 'review_secret_key');
is(red('passphrase = correct horse battery'), 'passphrase = ***', 'review_passphrase_spaces');
is(red('pw=geheim1'), 'pw=***', 'review_pw');
is(red('ftp://user:pa/ss@host/x'), 'ftp://user:***@host/x', 'review_url_password_with_slash');
is(red("account default\npassword S3cret!xy\nfrom a"), "account default\npassword ***\nfrom a", 'review_msmtp_form');
is(red('authorization: bearer abcdefghijkl'), 'authorization: bearer ***', 'review_auth_lowercase');
is(red('Authorization: Basic dXNlcjpwYXNzd29yZA=='), 'Authorization: Basic ***', 'review_auth_basic');
is(red('Basic configuration loaded'), 'Basic configuration loaded', 'review_no_basic_false_positive');
is(red('Token expired, renewing'), 'Token expired, renewing', 'review_no_token_word_false_positive');
is(red('?a=1&client_secret=xyz&b=2'), '?a=1&client_secret=***&b=2', 'review_query_client_secret');

# Schluesselnamen
ok(rp_is_secretkey($_), "secretkey_$_") for qw(Pass Pass_raw Brokerpass influxdbpass BOT_TOKEN aktionstoken APIKEY apiKey api_key
	secret_key passphrase passcode pw pin client_secret refresh_token Credentials_raw https-private-key key PHPSESSID admin_password);
ok(!rp_is_secretkey($_), "notsecretkey_$_") for qw(Bypass_ports bypass Compass keyboard keymap passthrough_mode Brokeruser
	Ipaddress units sort_key_order Cloudurl spinner);

# Kurze/numerische Geheimnisse nur als ganzes Wort
is(rp_redact('pin 4711 port 47110 x4711', ['4711']), 'pin *** port 47110 x4711', 'short_secret_word_boundary');
is(rp_redact('k=abcdefghij1 xabcdefghij1y', ['abcdefghij1']), 'k=*** x***y', 'long_secret_anywhere');

# Pfad-Ausnahme nur fuer vorhandene Dateien; Passwort mit / wird erfasst
my %h2;
rp_collect({ Pass => '/Pw2024', Keyfile => "$tmp/general.json" }, undef, \%h2);
ok($h2{'/Pw2024'}, 'secret_slash_password_collected');
ok(!$h2{"$tmp/general.json"}, 'existing_path_not_secret');

# msmtprc mit "password wert"
writefile("$tmp/msmtprc", "account default\nhost smtp.example.com\nuser me\npassword SmtpGeheim9\n");
@main::RP_SPACEFILES = ("$tmp/msmtprc");
my %s3 = map { $_ => 1 } @{ rp_secrets() };
ok($s3{'SmtpGeheim9'}, 'secret_msmtprc');
ok(!$s3{'smtp.example.com'}, 'no_secret_msmtp_host');

# Repo-Erkennung: reservierte Pfade
is(rp_github_repo('https://github.com/sponsors/jan'), '', 'repo_sponsors_rejected');
is(rp_github_repo('https://github.com/orgs/foo/people', 'https://github.com/foo/bar/wiki'), 'foo/bar', 'repo_skips_reserved_then_wiki');

# Aktion redact
rp_action('redact', undef, JSON->new->utf8->encode({ title => 'Fehler mit mqttGeheim1', description => 'apikey: zzz-123 klappt nicht' }));
is($main::response{fields}{title}, 'Fehler mit ***', 'action_redact_title');
is($main::response{fields}{description}, 'apikey: ***', 'action_redact_description');
rp_action('redact', undef, 'kein json');
is($main::response{error}, 1, 'action_redact_invalid');

my $deep = rp_redact_deep({ a => [ 'x mqttGeheim1' ], b => 'ok' }, $secrets);
is($deep->{a}[0], 'x ***', 'redact_deep');

# --- GitHub-Repo aus Plugin-Links ---
is(rp_github_repo('https://raw.githubusercontent.com/jan21493/LoxBerry-Plugin-Weather4Lox/v4-prod/release.cfg'), 'jan21493/LoxBerry-Plugin-Weather4Lox', 'repo_raw');
is(rp_github_repo('', undef, 'https://github.com/Strike1988/LoxBerry-Plugin-Matter4Lox'), 'Strike1988/LoxBerry-Plugin-Matter4Lox', 'repo_website');
is(rp_github_repo('https://github.com/a/b.git'), 'a/b', 'repo_dotgit');
is(rp_github_repo('https://music-server.net/download/release.cfg', 'https://www.loxwiki.eu/x'), '', 'repo_none');

# --- Log-Zugriff nur unter dem Log-Verzeichnis ---
make_path("$tmp/log/plugins/x");
my @lines = map { "<INFO> Zeile $_" } 1..400;
writefile("$tmp/log/plugins/x/test.log", join("\n", @lines) . "\n<ERROR> token=abc12345<br>\n");
writefile("$tmp/outside.log", "geheim\n");
$main::RP_LOGROOT = "$tmp/log/";
my $tail = rp_tail("$tmp/log/plugins/x/test.log");
my @t = split /\n/, $tail;
is(scalar(@t), $main::RP_LOGLINES, 'tail_linecount');
is($t[-1], '<ERROR> token=abc12345', 'tail_strips_br');
is(red($t[-1]), '<ERROR> token=***', 'tail_redacted');
ok(!defined rp_tail("$tmp/outside.log"), 'tail_outside_refused');
ok(!defined rp_tail("$tmp/log/../outside.log"), 'tail_dotdot_refused');
ok(!defined rp_tail("$tmp/log/missing.log"), 'tail_missing');

done_testing();

sub encode_json_chars { return Encode::decode('UTF-8', JSON->new->utf8->canonical->encode($_[0])) }
