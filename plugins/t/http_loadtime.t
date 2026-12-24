use strict;
use warnings;

use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use Test::More;

my $dir = tempdir(CLEANUP => 1);
my $plugin = "$FindBin::Bin/../node.d/http_loadtime.in";
make_path("$dir/plugins", "$dir/bin");
copy("$FindBin::Bin/../plugin.sh.in", "$dir/plugins/plugin.sh") or die $!;

# Record the requests rather than contacting HTTP servers.
open my $wget, '>', "$dir/bin/wget" or die $!;
print {$wget} <<'SH';
#!/bin/sh
printf '%s\n' "$@" >> "$WGET_LOG"
SH
close $wget or die $!;
chmod 0755, "$dir/bin/wget" or die $!;

my @urls = (
    'http://localhost/plain-path',
    'http://localhost/?munin_http_loadtime=foo-front-60',
    'https://example.invalid/a%20b?q=x',
);
my @fields = (
    'http___localhost_plain_path',
    'http___localhost__munin_http_loadtime_foo_front_60',
    'https___example_invalid_a_20b_q_x',
);

local %ENV = %ENV;
$ENV{MUNIN_LIBDIR} = $dir;
$ENV{MUNIN_PLUGSTATE} = "$dir/state";
$ENV{PATH} = "$dir/bin:$ENV{PATH}";
$ENV{WGET_LOG} = "$dir/wget.log";
$ENV{target} = join(',', @urls);
$ENV{requisites} = 'false';
$ENV{cookies} = 'true';
$ENV{warning} = '5';
$ENV{critical} = '30';
$ENV{"$fields[1]_warning"} = '7';

sub run_plugin {
    open my $fh, '-|', 'sh', $plugin, @_ or die $!;
    my $output = do { local $/; <$fh> };
    ok(close($fh), "http_loadtime @_ exits successfully");
    return $output;
}

my $config = run_plugin('config');
my $fetch = run_plugin();

my @config_fields = $config =~ /^(\S+)\.label /mg;
my @fetch_fields = $fetch =~ /^(\S+)\.value /mg;
is_deeply(\@config_fields, \@fields, 'config uses valid, stable field names');
is_deeply(\@fetch_fields, \@fields, 'fetch uses the same field names');

for my $field (@fields) {
    like($config, qr/^\Q$field\E\.info page load time$/m, "info for $field");
    like($config, qr/^\Q$field\E\.critical 30$/m, "critical threshold for $field");
    like($fetch, qr/^\Q$field\E\.value [0-9.eE+-]+$/m, "value for $field");
}
like($config, qr/^\Q$fields[0]\E\.warning 5$/m, 'global warning threshold');
like($config, qr/^\Q$fields[1]\E\.warning 7$/m, 'per-field warning threshold');

open my $log, '<', $ENV{WGET_LOG} or die $!;
my $requests = do { local $/; <$log> };
close $log or die $!;
for my $url (@urls) {
    like($requests, qr/^\Q$url\E$/m, "request keeps original URL $url");
}
like(
    $requests,
    qr{^\Q$dir/state/http_loadtime/http___localhost_?munin_http_loadtime=foo_front_60.cookies.txt\E$}m,
    'existing cookie filename is preserved',
);

done_testing;
