use strict;
use warnings;

use Test::More;
use English qw(-no_match_vars $EVAL_ERROR $EFFECTIVE_USER_ID);
use File::Temp qw(tempdir);
use Fcntl qw(:mode);

use FindBin;
use lib "$FindBin::Bin/../lib";
use lib "$FindBin::Bin/../../common/lib";

use Munin::Node::SafePath qw(assert_safe_path open_safe_log);

my $uid = $EFFECTIVE_USER_ID;
# Use a parent owned by the current user (not world-writable /tmp).
my $dir = tempdir(DIR => $FindBin::Bin, CLEANUP => 1);
my $log = "$dir/munin-node.log";

# A missing final file is allowed so the daemon can create it.
ok(assert_safe_path($log, $uid, 1), 'missing final file is allowed');

my $fh = open_safe_log($log, $uid);
ok(defined $fh, 'open_safe_log creates and opens the log file');
print {$fh} "first line\n";
close $fh or die "close failed: $!";

open my $check, '<', $log or die "open failed: $!";
is(<$check>, "first line\n", 'log file is writable');
close $check;

ok(open_safe_log($log, $uid), 'existing root-owned log file is accepted');

# Existing final file must not be group/world writable.
chmod 0664, $log or die "chmod failed: $!";
eval { assert_safe_path($log, $uid) };
like($EVAL_ERROR, qr/writable by group or others/, 'group/world-writable file is rejected');
chmod 0640, $log or die "chmod failed: $!";

# Symlink in the final component is rejected even with O_NOFOLLOW.
my $target = "$dir/target";
open my $t, '>', $target or die "open failed: $!";
print {$t} "secret\n";
close $t;
my $symlink = "$dir/link.log";
symlink($target, $symlink) or die "symlink failed: $!";
eval { open_safe_log($symlink, $uid) };
like($EVAL_ERROR, qr/symlink/, 'symlink at final component is rejected');

# Symlink in a parent component is rejected (including via pid_file checks).
my $linkdir = "$dir/parent-link";
symlink($dir, $linkdir) or die "symlink failed: $!";
eval { assert_safe_path("$linkdir/foo.pid", $uid, 1) };
like($EVAL_ERROR, qr/symlink/, 'symlink in parent component is rejected');

# A directory writable by the group or others is rejected.
my $writable = "$dir/group-writable";
mkdir $writable, 0775 or die "mkdir failed: $!";
chmod 0775, $writable or die "chmod failed: $!";
eval { assert_safe_path("$writable/munin-node.log", $uid, 1) };
like($EVAL_ERROR, qr/writable by group or others/, 'group-writable parent is rejected');

# Intermediate component must be a directory.
open my $plain, '>', "$dir/plain" or die "open failed: $!";
close $plain;
eval { assert_safe_path("$dir/plain/child", $uid, 1) };
like($EVAL_ERROR, qr/not a directory/, 'non-directory parent is rejected');

# Relative and malformed paths are rejected.
eval { assert_safe_path('var/log/munin/munin-node.log', $uid, 1) };
like($EVAL_ERROR, qr/relative/, 'relative path is rejected');
eval { assert_safe_path("/$dir/../$dir/ok", $uid, 1) };
like($EVAL_ERROR, qr/\.\./, 'dotdot traversal is rejected');

# Ownership mismatch can only be tested when running as root.
SKIP: {
    skip 'cannot chown to another uid without root', 1 if $uid != 0;
    my $other = "$dir/other-owner.log";
    open my $o, '>', $other or die "open failed: $!";
    close $o;
    chown 65534, 65534, $other or die "chown failed: $!";
    eval { assert_safe_path($other, 0, 0) };
    like($EVAL_ERROR, qr/not owned by uid 0/, 'file owned by another uid is rejected');
}

done_testing();
