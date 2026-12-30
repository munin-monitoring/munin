# -*- perl -*-
use warnings;
use strict;

use Test::More tests => 17;

use_ok('Munin::Master::LimitsOld');

# Test values
my $severities_csv = ["ok,warning,critical,unknown"];
my $severities_mix = [ "ok,Warning, CRITICAL", "unknown" ];
my $severities_bad = [ "ok", "warning", "critical", "unknown", "fluffy" ];
my $severities_dup = [ "ok", "warning", "ok", "critical", "unknown" ];

# Result value (must be sorted)
my $severities = [ "critical", "ok", "unknown", "warning" ];

is_deeply( Munin::Master::LimitsOld::validate_severities($severities),
    $severities, "validate always-send" );

is_deeply( Munin::Master::LimitsOld::validate_severities($severities_csv),
    $severities, "validate always-send (comma separated)" );

is_deeply( Munin::Master::LimitsOld::validate_severities($severities_mix),
    $severities, "validate always-send (mixed separation and case)" );

is_deeply( Munin::Master::LimitsOld::validate_severities($severities_bad),
    $severities, "validate always-send (with bad value)" );

is_deeply( Munin::Master::LimitsOld::validate_severities($severities_dup),
    $severities, "validate always-send (with duplicate value)" );

is_deeply( Munin::Master::LimitsOld::validate_severities([]),
    [], "validate always-send (with empty list)" );

# A bare '$' (not followed by '{') in a template must be emitted literally
# and must not make message_expand() loop forever.
my $bare_dollar_hash = { host => 'h1' };
is(
    Munin::Master::LimitsOld::message_expand(
        $bare_dollar_hash, 'cost is 5$ per unit ${var:host}', ''
    ),
    'cost is 5$ per unit h1',
    'bare dollar in template is literal and terminates'
);

# --- command mode: node-supplied values must never be embedded ---
# The contact "command" is exec'd through the shell; values coming from
# the datafile (a node controls them) have to be passed as argv instead.
my $exp_hash = {
    worst  => 'CRITICAL',
    group  => 'g',
    host   => 'h1',
    plugin => 'pwn"; touch /tmp/x; echo "y',
    fields => 'f1 f2',
    f1     => { label => 'Label one', value => '1' },
    f2     => { label => 'Label two', value => '2' },
};

is(
    Munin::Master::LimitsOld::message_expand(
        $exp_hash, 'host=${var:host}', ''
    ),
    'host=h1',
    'text mode still embeds raw values (message goes to stdin as data)'
);

my @args = ();
my $cmd  = Munin::Master::LimitsOld::message_expand(
    $exp_hash,
    'mail -s "Munin ${var:worst}: ${var:group}::${var:host}::${var:plugin}" u@h',
    \@args
);
is( $cmd, 'mail -s "Munin ${1}: ${2}::${3}::${4}" u@h',
    'command mode emits ${N} placeholders instead of values' );
is_deeply(
    \@args,
    [ 'CRITICAL', 'g', 'h1', 'pwn"; touch /tmp/x; echo "y' ],
    'command mode collects the raw values in order'
);

@args = ();
$cmd = Munin::Master::LimitsOld::message_expand(
    $exp_hash, '${loop<,>:fields ${var:label}=${var:value}}', \@args );
is( $cmd, '${1}=${2},${3}=${4}', 'loop placeholders stay in output order' );
is_deeply( \@args, [ 'Label one', '1', 'Label two', '2' ],
    'loop collects values in order' );

@args = ();
$cmd = Munin::Master::LimitsOld::message_expand(
    $exp_hash, 'x${if:nosuchfield ignored}y${var:host}z', \@args );
is( $cmd, 'xy${1}z',
    'false if-branch contributes no text and no arguments' );
is_deeply( \@args, ['h1'], 'only taken branches collect values' );

# POSIX sh needs ${10} for arguments beyond the 9th; bare $10 is $1 followed
# by a literal 0.
my $many_hash = {};
my $many_tmpl = 'echo ';
for my $i (1 .. 10) {
    $many_hash->{"q$i"} = chr(96 + $i) x 2;
    $many_tmpl .= '${var:q' . $i . '}';
}
@args = ();
$cmd = Munin::Master::LimitsOld::message_expand($many_hash, $many_tmpl, \@args);
open my $sh, '-|', '/bin/sh', '-c', $cmd, 'munin-contact', @args
    or die "cannot run /bin/sh: $!";
my $out = do { local $/; <$sh> };
close $sh or die "cannot close /bin/sh pipe: $!";
is( $out, "aabbccddeeffgghhiijj\n",
    'placeholders beyond $9 expand from the right argv element' );
is_deeply( \@args,
    [ 'aa', 'bb', 'cc', 'dd', 'ee', 'ff', 'gg', 'hh', 'ii', 'jj' ],
    'all ten values are collected as argv' );
