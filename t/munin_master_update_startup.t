use strict;
use warnings;

use lib qw(lib t/lib);

use DBI;
use POSIX ();
use Test::More;

use TestState;
use TestUtils;

# Runs script/munin-update itself. The other update tests call
# Munin::Master::Update directly, so they do not notice when the script
# breaks between the command line and Munin::Master::Update->new().
#
# No node is needed: nothing listens on the port of the hosts below, and
# the log tells which hosts munin-update tried to contact, and from which
# process.

my $script = "script/munin-update";

# munin-update refuses to run as root, but the dev container runs the suite
# as root. The script gets started as "nobody" in that case.
my ($uid, $gid);
if ($> == 0) {
    ($uid, $gid) = (getpwnam("nobody"))[2, 3];
    plan skip_all => "running as root, and there is no user 'nobody'"
        unless defined $uid;
}

my $dir = TestState::state_dir();
my $conffile = "$dir/munin.conf";
{
    open my $fh, '>', $conffile or die "cannot write $conffile: $!";
    print $fh "dbdir   $dir\n";
    print $fh "logdir  $dir\n";
    print $fh "rundir  $dir\n";
    print $fh "fork    yes\n";
    print $fh "timeout 60\n";
    for my $host (qw(alpha.example.com beta.example.com)) {
        print $fh "[$host]\n";
        print $fh "    address 127.0.0.1\n";
        print $fh "    port 1\n";
    }
    close $fh;
}
if (defined $uid) {
    chown($uid, $gid, $dir, $conffile) == 2 or die "cannot chown $dir: $!";
}

# Returns the exit status and everything the script printed.
sub munin_update {
    my @args = @_;

    my $pid = open(my $out, '-|');
    die "cannot fork: $!" unless defined $pid;
    if ($pid == 0) {
        open(STDERR, '>&', \*STDOUT);
        if (defined $uid) {
            POSIX::setgid($gid);
            POSIX::setuid($uid);
        }
        # -T is on the #! line, so perl wants it here too
        exec($^X, '-T', '-Iblib/lib', '-Iblib/arch', $script,
            '--config', $conffile, '--screen', @args)
            or POSIX::_exit(127);
    }
    my $log = do { local $/; <$out> };
    close($out);

    return ($?, $log);
}

# The pid of munin-update itself.
sub main_pid {
    my ($log) = @_;

    my ($pid) = $log =~ /\[(\d+)\]: .*Starting munin-update/;
    return $pid || 0;
}

# The hosts munin-update tried to contact, with the pid that did it.
sub contacted_hosts {
    my ($log) = @_;

    my %pid_by_host;
    while ($log =~ /starting work in (\d+) for (\S+)/g) {
        $pid_by_host{$2} = $1;
    }
    return \%pid_by_host;
}

# The settings as the other programs see them.
sub stored_param {
    my ($name) = @_;

    my $value;
    if (-e "$dir/datafile.sqlite") {
        my $dbh = DBI->connect("dbi:SQLite:dbname=$dir/datafile.sqlite",
            "", "", { RaiseError => 1, ReadOnly => 1 });
        ($value) = $dbh->selectrow_array(
            "SELECT value FROM param WHERE name = ?", undef, $name);
        $dbh->disconnect();
    }
    return $value;
}

TestUtils::alarm_or_die(60);

subtest "settings come from the configuration file" => sub {
    my ($status, $log) = munin_update('--verbose');

    is($status, 0, "munin-update exits 0") or diag($log);
    unlike($log, qr/\[debug\]/, "no debug messages");

    my $pid_by_host = contacted_hosts($log);
    is_deeply([sort keys %$pid_by_host],
        ['alpha.example.com', 'beta.example.com'], "all hosts are contacted");
    cmp_ok($pid_by_host->{'beta.example.com'} || 0, '!=', main_pid($log),
        "a worker process contacts the host");

    is(stored_param('fork'), 1, "fork is stored in the database");
    is(stored_param('timeout'), 60, "timeout is stored in the database");
};

subtest "arguments override the configuration file" => sub {
    my ($status, $log) = munin_update('--debug', '--nofork',
        '--timeout', 7, '--host', 'beta.example.com');

    is($status, 0, "munin-update exits 0") or diag($log);
    like($log, qr/\[debug\]/, "--debug enables debug messages");

    my $pid_by_host = contacted_hosts($log);
    is_deeply([sort keys %$pid_by_host], ['beta.example.com'],
        "--host limits the hosts");

    cmp_ok($pid_by_host->{'beta.example.com'} || -1, '==', main_pid($log),
        "--nofork contacts the host from the main process");

    is(stored_param('fork'), 0, "--nofork is stored in the database");
    is(stored_param('timeout'), 7, "--timeout is stored in the database");
};

alarm(0);

done_testing();
