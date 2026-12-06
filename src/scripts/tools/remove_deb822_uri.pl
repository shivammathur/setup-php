use strict;
use warnings 'all', FATAL => 'inplace';

my $target = shift @ARGV;
my $scheme = $target =~ m{^//} ? qr{https?:} : '';
my $target_uri = qr{^$scheme\Q$target\E/*\h*$};

sub filter_stanza {
    my @lines = @_;
    my ($in_uris, $removed, $has_uris);

    for my $line (@lines) {
        next if $line =~ /^#/;
        if ($line =~ /^\S/) {
            $in_uris = $line =~ /^URIs:/i;
        }
        next unless $in_uris;
        my ($prefix, $value, $ending) = $line =~ /^(URIs:\h*|\h+)([^\r\n]*)(\r?\n?)\z/i;
        next unless defined $value;

        # Keep each URI's trailing whitespace so neighboring entries retain their formatting.
        my @uris = $value =~ /\S+\h*/g;
        my @keep = grep { !/$target_uri/ } @uris;
        $has_uris ||= @keep;
        next if @keep == @uris;

        $removed = 1;
        $line = $prefix . join('', @keep) . $ending;
        $line = '' if $line =~ /^\s*$/;  # An empty continuation would end the stanza.
    }

    return () if $removed && !$has_uris;
    return @lines;
}

my @stanza;
while (<>) {
    push @stanza, $_;
    if (/^\s*$/ || eof) {
        print filter_stanza(@stanza);
        @stanza = ();
    }
}
