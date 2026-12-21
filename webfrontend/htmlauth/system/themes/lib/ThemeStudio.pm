# LoxBerry Design Studio - Version: 4.0.1.67
package ThemeStudio;
use strict;
use warnings;
use JSON::PP ();
use Encode qw(encode);
use Cwd qw(realpath);
use File::Path qw(make_path);
use File::Temp qw(tempfile);
use Fcntl qw(:DEFAULT :flock);
use Errno qw(EAGAIN EWOULDBLOCK EINTR);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC sleep);
use Digest::SHA qw(sha256_hex);
use LoxBerry::System ();
use LoxBerry::Theme ();
our $VERSION = '4.0.1.67';
our $LOCK;

sub read_text {
    my ($path) = @_;
    open(my $fh, '<:encoding(UTF-8)', $path) or die "Cannot read $path: $!";
    local $/;
    my $text = <$fh>;
    close($fh) or die "Cannot close $path: $!";
    return $text // '';
}

sub tokens {
    my ($css) = @_;
    $css =~ s{/\*[\s\S]*?\*/}{}g;
    my %tokens;
    while ($css =~ /(--lb-[a-z0-9-]+)\s*:\s*([^;{}]+)\s*;/ig) {
        my ($key, $value) = ($1, $2);
        $value =~ s/^\s+|\s+$//g;
        $tokens{$key} = $value;
    }
    return \%tokens;
}

sub registry {
    my @themes;
    for my $theme (LoxBerry::Theme::list_themes()) {
        next if !$theme->{selectable} || $theme->{type} ne 'user';
        next if ref($theme->{studio}) eq 'HASH' && exists($theme->{studio}{visible}) && !$theme->{studio}{visible};
        my %public = %{$theme};
        delete @public{qw(config_path css_path)};
        $public{tokens} = $theme->{type} eq 'user' && ref($theme->{tokens}) eq 'HASH' ? $theme->{tokens} : tokens(read_text($theme->{css_path}));
        $public{custom_css} = '' if $theme->{type} eq 'core';
        $public{revision} = revision($theme);
        push @themes, \%public;
    }
    return \@themes;
}

sub revision {
    my ($theme) = @_;
    return '' if !$theme;
    return sha256_hex(encode('UTF-8', read_text($theme->{config_path}) . read_text($theme->{css_path})));
}

sub json_script {
    my ($value) = @_;
    my $json = JSON::PP->new->canonical->encode($value);
    $json =~ s/</\\u003c/g;
    $json =~ s/>/\\u003e/g;
    $json =~ s/&/\\u0026/g;
    $json =~ s/\x{2028}/\\u2028/g;
    $json =~ s/\x{2029}/\\u2029/g;
    return $json;
}

sub language {
    my $lang = LoxBerry::System::lblanguage();
    my %phrases = LoxBerry::System::readlanguage(undef, undef, 1);
    my %dictionary;
    # Das SDK liefert Systemphrasen als UTF-8-Bytes und ergänzt fehlende Übersetzungen aus Englisch.
    for my $key (keys %phrases) {
        next if $key !~ /^THEMES\.(.+)$/;
        my $name = $1;
        my $value = $phrases{$key};
        $dictionary{$name} = Encode::is_utf8($value) ? $value : Encode::decode('UTF-8', $value);
    }
    return ($lang, \%dictionary);
}

# Pro Anfrage einen SDK-Log mit Aktion und Theme-ID verwenden.
my ($action_log, $action_name, $action_theme);
my $log_attempted = 0;

sub begin_action {
    ($action_name, $action_theme) = @_;
    $action_theme = valid_id($action_theme) ? $action_theme : '(invalid)';
    log_event('INF', 'Started');
}

sub log_event {
    my ($level, $message) = @_;
    my $ok = eval {
        require LoxBerry::Log;
        if (!$log_attempted) {
            $log_attempted = 1;
            $action_log = LoxBerry::Log->new(
                package => 'themes', name => 'studio',
                filename => "$LoxBerry::System::lbslogdir/themes/ds-studio.log", append => 1,
                loglevel => LoxBerry::System::systemloglevel(), stdout => 0, stderr => 0,
            );
        }
        if ($action_log) {
            my $context = ($action_name // 'studio') . ' [' . ($action_theme // '-') . ']';
            $action_log->$level("$context: $message");
        }
        1;
    };
    warn "Studio logging failed: $@" if !$ok;
    return $action_log;
}

# Technische Fehler mit Detail-Link und gegebenenfalls Logdatei melden.
sub technical_error {
    my ($key, $message, $detail) = @_;
    my $log = log_event('ERR', $message . (defined($detail) && $detail ne '' ? "\n$detail" : ''));
    my $sent;
    my $ok = eval {
        require LoxBerry::Log;
        my (undef, $dictionary) = eval { language() };
        $dictionary ||= {};
        my $text = $dictionary->{$key} // $dictionary->{TECHNICAL_OPERATION_FAILED} // $message;
        my %notification = (
            PACKAGE => 'themes', NAME => $key, SEVERITY => 3,
            MESSAGE => $text, LINK => '/admin/system/themes/studio.cgi',
        );
        $notification{LOGFILE} = $log->filename if $log && $log->filename;
        $sent = LoxBerry::Theme::notify_error(\%notification);
        1;
    };
    warn "Studio notification failed: " . ($@ || 'SDK returned no confirmation') . "\n"
        if !$ok || !$sent;
    return $sent ? 1 : 0;
}

# Bereits gespeicherte Themes bleiben bei einem Fehler der Header-Erzeugung gespeichert.
sub regenerate_legacy_headers {
    my $ok = eval {
        my $log = log_event('INF', 'Regenerating legacy headers');
        LoxBerry::Theme::regenerate_legacy_headers($log);
        log_event('OK', 'Legacy headers regenerated');
        1;
    };
    if (!$ok) {
        my $detail = $@;
        technical_error('TECHNICAL_HEADERS_FAILED', 'Theme saved, but legacy headers could not be regenerated', $detail);
        return 0;
    }
    return 1;
}

sub response {
    my ($status, $payload) = @_;
    if (defined($action_name) && $status =~ /^2[0-9][0-9]/) {
        log_event('OK', 'Completed');
    }
    print "Status: $status\r\nContent-Type: application/json; charset=utf-8\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n\r\n";
    print JSON::PP->new->utf8->canonical->encode($payload);
    exit;
}

sub error {
    my ($status, $key, $message, $detail) = @_;
    if ($key eq 'STUDIO_BUSY') {
        log_event('WARN', "$status $key: $message");
    } elsif ($status =~ /^5[0-9][0-9]/) {
        technical_error('TECHNICAL_OPERATION_FAILED', "$key: $message", $detail);
    } elsif (defined $action_name) {
        log_event('WARN', "$status $key: $message");
    }
    response($status, { ok => JSON::PP::false, error_key => $key, error => $message });
}

sub request {
    error('405 Method Not Allowed', 'methodNotAllowed', 'POST required') if ($ENV{REQUEST_METHOD} // '') ne 'POST';
    error('415 Unsupported Media Type', 'invalidJsonPayload', 'JSON required') if ($ENV{CONTENT_TYPE} // '') !~ m{\Aapplication/json(?:\s*;[^\r\n]*)?\z}i;
    # A custom header and no CORS permission prevent cross-origin form submissions.
    error('403 Forbidden', 'forbiddenOrigin', 'Invalid Studio request') if ($ENV{HTTP_X_LOXBERRY_STUDIO} // '') ne '1';
    error('403 Forbidden', 'forbiddenOrigin', 'Cross-site request rejected') if ($ENV{HTTP_SEC_FETCH_SITE} // '') eq 'cross-site';
    if (defined $ENV{HTTP_ORIGIN}) {
        my ($host) = $ENV{HTTP_ORIGIN} =~ m{\Ahttps?://([^/]+)\z}i;
        error('403 Forbidden', 'forbiddenOrigin', 'Cross-origin request rejected') if !defined $host || lc($host) ne lc($ENV{HTTP_HOST} // '');
    }
    my $length = $ENV{CONTENT_LENGTH} // '';
    error('400 Bad Request', 'invalidJsonPayload', 'Invalid content length') if $length !~ /\A[0-9]+\z/ || $length == 0;
    error('413 Payload Too Large', 'payloadTooLarge', 'Request exceeds 12 MiB') if $length > 12 * 1024 * 1024;
    binmode(STDIN);
    my $raw = '';
    while (length($raw) < $length) {
        my $got = read(STDIN, my $part, $length - length($raw));
        error('400 Bad Request', 'invalidJsonPayload', 'Incomplete request') if !defined $got || !$got;
        $raw .= $part;
    }
    my $data = eval { JSON::PP->new->utf8->decode($raw) };
    error('400 Bad Request', 'invalidJsonPayload', 'Invalid JSON object') if $@ || ref($data) ne 'HASH';
    return $data;
}

# Studio CSS may refer only to served theme assets, raster data, and local fragments.
sub css_resources_allowed {
    my ($css) = @_;
    return 0 if $css =~ /[\\\x00]/;
    # Inspect the original CSS, including comment markers inside quoted strings.
    return 0 if $css =~ /\@import\b|\b(?:image-set|image|src)\s*\(/i;
    while ($css =~ /\burl\s*\(/ig) {
        my $resume = pos($css);
        return 0 unless $css =~ /\G\s*(?:"([^"]*)"|'([^']*)'|([^\s"'()]+))\s*\)/gc;
        my $url = $1 // $2 // $3;
        # A quoted match can span more than one CSS token. Inspect inner URL markers too.
        pos($css) = $resume;
        next if $url =~ /\A#[a-zA-Z0-9_-]+\z/;
        # SVG used as a CSS image cannot run scripts or load external resources.
        next if $url =~ m{\Adata:image/svg\+xml[;,]}i;
        next if $url =~ m{\Adata:image/(?:png|jpe?g|gif|webp);base64,[A-Za-z0-9+/=]+\z}i;
        return 0 if $url !~ m{\A(?:/admin/system/themes/theme-file[.]cgi/)?assets/(?:[A-Za-z0-9_-]+/)*[A-Za-z0-9_.-]+[.](?:png|jpe?g|gif|webp|svg|woff2?)(?:\?v=[A-Za-z0-9._-]+)?\z}i;
    }
    return 1;
}

sub refresh_active_theme_headers {
    my ($id) = @_;
    my $active = LoxBerry::Theme::current_theme();
    regenerate_legacy_headers() if $active && $active->{id} eq $id;
}

sub valid_id {
    my ($id) = @_;
    return defined($id) && !ref($id) && $id =~ /\A[a-z0-9][a-z0-9-]{0,63}\z/;
}

sub user_roots {
    my $config = "$LoxBerry::System::lbsconfigdir/themes";
    my $data = "$LoxBerry::System::lbsdatadir/themes";
    for my $dir ($config, $data) {
        make_path($dir, { mode => 0755 }) if !-d $dir;
        die "Unsafe user theme directory" if -l $dir || !-d $dir;
        my $parent = realpath($dir . '/..');
        my $resolved = realpath($dir);
        die "Unsafe user theme directory" if !defined $parent || !defined $resolved || $resolved ne "$parent/themes";
    }
    return ($config, $data);
}

sub lock {
    my ($config) = user_roots();
    my $path = "$config/.studio.lock";
    die 'Unsafe Studio lock' if -l $path;
    sysopen($LOCK, $path, O_CREAT | O_RDWR, 0600) or die "Cannot open Studio lock: $!";
    # Belegte Sperren höchstens fünf Sekunden lang mit kurzen Pausen erneut prüfen.
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + 5;
    while (!flock($LOCK, LOCK_EX | LOCK_NB)) {
        my $reason = 0 + $!;
        if ($reason != EAGAIN && $reason != EWOULDBLOCK && $reason != EINTR) {
            my $message = "$!";
            close($LOCK);
            undef $LOCK;
            die "Cannot lock Studio: $message";
        }
        if (clock_gettime(CLOCK_MONOTONIC) >= $deadline) {
            close($LOCK);
            undef $LOCK;
            error('503 Service Unavailable', 'STUDIO_BUSY', 'Studio is busy; retry shortly');
        }
        sleep(0.05);
    }
    return $LOCK;
}

sub writable_theme {
    my ($id, $deleting) = @_;
    error('400 Bad Request', 'invalidThemeId', 'Invalid theme id') if !valid_id($id);
    # Reserved IDs remain protected independently of metadata files and CSS availability.
    error('403 Forbidden', 'REGISTRY_PROTECTED', 'Core themes are read-only') if LoxBerry::Theme::is_core_theme($id);
    my $theme = LoxBerry::Theme::get_theme($id);
    if ($theme && ref($theme->{studio}) eq 'HASH') {
        my $permission = $deleting ? 'deletable' : 'editable';
        error('403 Forbidden', 'REGISTRY_PROTECTED', 'Read-only theme') if ($theme->{studio}{mode} // '') eq 'readonly';
        error('403 Forbidden', 'REGISTRY_PROTECTED', 'Protected user theme') if exists $theme->{studio}{$permission} && !$theme->{studio}{$permission};
    }
    if ($deleting) {
        error('404 Not Found', 'themeNotFound', 'Theme is not registered') if !$theme;
        my $current = LoxBerry::Theme::current_theme();
        error('409 Conflict', 'REGISTRY_ACTIVE', 'The active theme cannot be deleted') if $current && $current->{id} eq $id;
    }
    user_roots();
    my @paths = LoxBerry::Theme::user_theme_paths($id);
    error('403 Forbidden', 'REGISTRY_PROTECTED', 'Reserved theme filename') if !@paths;
    for my $path (@paths) {
        die 'Unsafe theme file' if -l $path;
        die 'Theme target is not a file' if -e $path && !-f $path;
    }
    return $theme;
}

sub safe_asset {
    my ($relative) = @_;
    die 'Invalid asset path' if $relative !~ m{\Aassets/(?:[A-Za-z0-9_-]+/)*[A-Za-z0-9_.-]+\z};
    my (undef, $root) = user_roots();
    my @parts = split '/', $relative;
    pop @parts;
    my $dir = $root;
    for my $part (@parts) {
        $dir .= "/$part";
        die 'Unsafe asset directory' if -l $dir;
        make_path($dir, { mode => 0755 }) if !-d $dir;
        die 'Unsafe asset directory' if !-d $dir;
    }
    my $path = "$root/$relative";
    die 'Unsafe asset file' if -l $path || (-e $path && !-f $path);
    return $path;
}

sub commit {
    my ($writes, $after_publish) = @_;
    my @staged;
    my @published;
    my $ok = eval {
        # Stage every file first. The registry JSON is always published last.
        for my $write (@{$writes}) {
            my ($target, $bytes, $mode) = @{$write};
            die 'Unsafe commit target' if -l $target || (-e $target && !-f $target);
            (my $dir = $target) =~ s{/[^/]+\z}{};
            my ($fh, $temp) = tempfile('.studio-XXXXXXXX', DIR => $dir, UNLINK => 0);
            push @staged, { target => $target, temp => $temp, old => undef };
            binmode($fh);
            print {$fh} $bytes or die "Cannot stage $target: $!";
            close($fh) or die "Cannot close $target: $!";
            chmod($mode, $temp) or die "Cannot set permissions: $!";
        }
        for my $item (@staged) {
            if (-f $item->{target}) {
                open(my $fh, '<:raw', $item->{target}) or die "Cannot snapshot target: $!";
                local $/;
                $item->{old} = <$fh>;
                close($fh) or die "Cannot close snapshot: $!";
                $item->{old_mode} = (stat($item->{target}))[2] & 0777;
            }
            rename($item->{temp}, $item->{target}) or die "Cannot publish $item->{target}: $!";
            push @published, $item;
        }
        # Keep snapshots until a dependent configuration update has succeeded.
        $after_publish->() if $after_publish;
        1;
    };
    my $failure = $@;
    if (!$ok) {
        log_event('WARN', "Publishing failed; restoring " . scalar(@published) . " file(s)");
        for my $item (reverse @published) {
            if (defined $item->{old}) {
                (my $dir = $item->{target}) =~ s{/[^/]+\z}{};
                my ($fh, $temp) = tempfile('.studio-rollback-XXXXXXXX', DIR => $dir, UNLINK => 0);
                binmode($fh);
                print {$fh} $item->{old} or die 'Cannot restore theme';
                close($fh) or die 'Cannot close restored theme';
                chmod($item->{old_mode}, $temp);
                rename($temp, $item->{target}) or die 'Cannot restore theme';
            } else { unlink($item->{target}) or die 'Cannot remove incomplete theme'; }
        }
    }
    unlink($_->{temp}) for grep { -f $_->{temp} } @staged;
    log_event('OK', 'Previous theme files restored') if !$ok;
    die $failure if !$ok;
    return 1;
}

sub delete_theme {
    my ($theme) = @_;
    my @moved;
    my $ok = eval {
        # Remove the registry entry first and retain both files until staging succeeds.
        for my $path ($theme->{config_path}, $theme->{css_path}) {
            (my $dir = $path) =~ s{/[^/]+\z}{};
            my ($fh, $temp) = tempfile('.studio-delete-XXXXXXXX', DIR => $dir, UNLINK => 0);
            close($fh);
            unlink($temp) or die 'Cannot prepare deletion';
            rename($path, $temp) or die "Cannot stage deletion: $!";
            push @moved, [$path, $temp];
        }
        1;
    };
    my $failure = $@;
    if (!$ok) { rename($_->[1], $_->[0]) or die 'Cannot restore deleted theme' for reverse @moved; die $failure; }
    unlink($_->[1]) or die 'Cannot finalize deletion' for @moved;
    cleanup_unused_theme_wallpapers($theme->{id});
}

sub cleanup_unused_theme_wallpapers {
    my ($id) = @_;
    eval { prune_theme_wallpapers($id); 1 }
        or log_event('WARN', 'Could not clean up wallpaper files: ' . $@);
    return 1;
}

# Remove only generated uploads owned by this theme and unused by other themes.
sub prune_theme_wallpapers {
    my ($id) = @_;
    return if !valid_id($id);
    my ($config, $data) = user_roots();
    my @references;
    for my $root ([$config, 'json'], [$data, 'css']) {
        opendir(my $dh, $root->[0]) or die "Cannot inspect theme references: $!";
        my @names = grep { /\.\Q$root->[1]\E\z/ } readdir($dh);
        closedir($dh);
        for my $name (@names) {
            my $path = "$root->[0]/$name";
            return if -l $path;
            push @references, read_text($path) if -f $path;
        }
    }
    for my $stem ($id, $id eq 'user-liquid-glass' ? ('theme-liquid-glass') : ()) {
        my $relative = "assets/images/$stem";
        my $dir = "$data/$relative";
        next if !-d $dir || -l "$data/assets" || -l "$data/assets/images" || -l $dir;
        opendir(my $dh, $dir) or die "Cannot inspect wallpapers: $!";
        my @files = grep { /\Awallpaper-[a-f0-9]{16}\.(?:png|jpe?g|gif|webp)\z/ } readdir($dh);
        closedir($dh);
        for my $file (@files) {
            # Also retain files referenced by relative URLs containing just the filename.
            next if grep { index($_, $file) >= 0 } @references;
            my $path = safe_asset("$relative/$file");
            unlink($path) or die "Cannot remove unused wallpaper: $!" if -f $path;
        }
    }
}
1;
