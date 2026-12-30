package Munin::Node::SafePath;

use strict;
use warnings;

use English qw(-no_match_vars);
use Errno qw(ENOENT);
use Exporter qw(import);
use Fcntl qw(O_WRONLY O_APPEND O_CREAT O_NOFOLLOW :mode);
use IO::Handle;

use constant GROUP_OTHER_WRITE => oct('022');

our @EXPORT_OK = qw(assert_safe_path open_safe_log);

# Reject symlinks and paths traversable/writable by another user.
sub assert_safe_path {
    my ($path, $uid, $allow_missing) = @_;

    die "Unsafe path: undefined or relative path\n"
        unless defined $path && $path =~ m{\A/};

    # Untaint: only characters valid for a configuration file path.
    $path =~ m{\A(/[\w.\-/]*)\z}
        or die "Unsafe path: invalid characters in '$path'\n";
    my $clean = $1;

    my @parts = grep { length } split m{/+}, $clean;
    my $current = '/';
    my $last = $#parts;

    for my $i (0 .. $last) {
        my $part = $parts[$i];
        $part =~ m{\A([^\0/]+)\z}
            or die "Unsafe path: invalid path component\n";
        $part = $1;
        die "Unsafe path: '.' or '..' component in '$path'\n"
            if $part eq '.' || $part eq '..';
        $current = ($current eq '/' ? '' : $current) . "/$part";

        my @stat = lstat($current);
        if (!@stat) {
            die "Unsafe path: cannot stat '$current': $OS_ERROR\n"
                unless $i == $last && $allow_missing && $! == ENOENT;
            last;
        }

        my $mode = $stat[2];
        my $owner = $stat[4];

        die "Unsafe path: symlink in '$current'\n" if S_ISLNK($mode);
        die "Unsafe path: '$current' is writable by group or others\n"
            if $mode & GROUP_OTHER_WRITE;

        if ($i == $last) {
            die "Unsafe path: '$current' is not a regular file\n"
                unless S_ISREG($mode);
            die "Unsafe path: '$current' is not owned by uid $uid\n"
                unless $owner == $uid;
        }
        else {
            die "Unsafe path: '$current' is not a directory\n"
                unless S_ISDIR($mode);
            die "Unsafe path: '$current' is not owned by uid $uid or root\n"
                unless $owner == $uid || $owner == 0;
        }
    }

    return $clean;
}

# Safely open an append-only log file, then verify the *opened* inode (not
# just the path) so a replacement between lstat() and open() is detected.
sub open_safe_log {
    my ($path, $uid) = @_;

    $path = assert_safe_path($path, $uid, 1);

    sysopen(my $fh, $path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW, 0640)
        or die "Could not open log file '$path': $OS_ERROR\n";

    my @stat = stat($fh)
        or die "Could not stat opened log file '$path': $OS_ERROR\n";

    die "Unsafe log file '$path': not a regular file\n"
        unless S_ISREG($stat[2]);
    die "Unsafe log file '$path': not owned by uid $uid\n"
        unless $stat[4] == $uid;
    die "Unsafe log file '$path': writable by group or others\n"
        if $stat[2] & GROUP_OTHER_WRITE;

    $fh->autoflush(1);

    return $fh;
}

1;

__END__

=head1 NAME

Munin::Node::SafePath - Fail-closed path validation for root-owned daemon files

=head1 SYNOPSIS

 use Munin::Node::SafePath qw(assert_safe_path open_safe_log);

 assert_safe_path($pid_file, $>);
 my $log_fh = open_safe_log($log_file, $>);

=head1 DESCRIPTION

Fail closed unless every path component is symlink-free, non-group/world-writable
and owned by the uid performing the open (or root for parent directories), and
the final target is a regular file owned by that uid.

=head2 assert_safe_path($path, $uid, $allow_missing)

Validate a path without opening it; returns the untainted path.

=head2 open_safe_log($path, $uid)

Validate and open an append-only log file, then verify the opened inode.

=cut
