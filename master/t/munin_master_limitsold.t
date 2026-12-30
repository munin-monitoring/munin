# -*- perl -*-
use warnings;
use strict;

use Test::More tests => 8;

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
