#!/usr/bin/env perl
#
# Copyright (c) 2026, Manfred Güntner
#   SPDX-License-Identifier: BSD-2-Clause
#

use v5.14;
use strict;
use warnings;
use open ':std', ':encoding(UTF-8)';
use Getopt::Std;

my $fence;
my @table;
my $term_width;
my $file_name;

# getopt here
sub usage {
  my ($exit_code) = @_;
  $exit_code //= 0;
  my $out = $exit_code ? *STDERR : *STDOUT;
  print $out <<"USAGE";
Usage: $0 [-h] [-w width] [-f file] [file]

Options:
  -h        Show this help message
  -w width  Set terminal width
  -f file   Input file (reads from STDIN if omitted)
USAGE
  exit $exit_code;
}

my %opts;
getopts('hw:f:', \%opts) or usage(2);
usage(0) if $opts{h};

if (defined $opts{w}) {
  if ($opts{w} =~ /^\d+$/ && $opts{w} > 0) {
    $term_width = $opts{w};
  } else {
    die "$0: invalid width '$opts{w}' (must be a positive integer)\n";
  }
}

if (defined $opts{f}) {
  die "$0: cannot use -f together with a positional file\n" if @ARGV;
  $file_name = $opts{f};
} elsif (@ARGV > 1) {
  usage(2);
} elsif (@ARGV == 1) {
  $file_name = $ARGV[0];
}

if (defined $file_name && $file_name ne '-') {
  die "$0: file '$file_name' not found\n"        unless -e $file_name;
  die "$0: '$file_name' is a directory\n"        if -d $file_name;
  die "$0: file '$file_name' is not readable\n"  unless -r $file_name;
  @ARGV = ($file_name);
} elsif (!defined $file_name && -t STDIN) {
  usage(2);
}
# end getopt

# terminal width without external depencies. works also in pipes
sub get_term_width {
  return $ENV{COLUMNS}
  if defined $ENV{COLUMNS} && $ENV{COLUMNS} =~ /^\d+$/ && $ENV{COLUMNS} > 0;
  my $stty = `stty size 2>/dev/null </dev/tty`;
  #return $2 if defined $stty && $stty =~ /^\s*\d+\s+(\d+)\s*$/;
  return $1 if defined $stty && $stty =~ /^\s*\d+\s+(\d+)\s*$/ && $1 > 0;
  my $tput = `tput cols 2>/dev/null`;
  #return $1 if defined $tput && $tput =~ /^\s*(\d+)\s*$/;
  return $1 if defined $tput && $tput =~ /^\s*(\d+)\s*$/ && $1 > 0;
  return 80;
}

$term_width = get_term_width()
  unless defined $term_width && $term_width =~ /^\d+$/ && $term_width > 0;

# calculate visible width of column. Ignores ANSI-codes,
# zero-width-chars nad counts wide/emojis as 2
sub vis_len {
  my ($s) = @_;
  $s =~ s/\e\[[0-9;]*m//g;

  my $w = 0;
  while ($s =~ /(\X)/g) {
    my $g = $1;
    next if $g =~ /^[\p{Cc}\p{Mn}\p{Me}\p{Cf}]+$/;
    $w += ($g =~ /[\p{Ea=W}\p{Ea=F}]/) ? 2 : 1;
  }
  return $w;
}

# Follow the active ANSI-SGR status, so styles will be closed properly
# on line break and after indet openend again

sub update_sgr {
  my ($sgr, $str) = @_;
  while ($str =~ /\e\[([0-9;]*)m/g) {
    my $codes = $1;
    $codes = '0' if $codes eq '';
    my @p = split /;/, $codes;
    while (@p) {
      my $c = shift @p;
      if ($c == 0) {
        %$sgr = ();
      } elsif ($c == 1 || $c == 2) {
        $sgr->{intensity} = $c;
      } elsif ($c == 22) {
        delete $sgr->{intensity};
      } elsif ($c == 3) {
        $sgr->{italic} = 3;
      } elsif ($c == 23) {
        delete $sgr->{italic};
      } elsif ($c == 4) {
        $sgr->{underline} = 4;
      } elsif ($c == 24) {
        delete $sgr->{underline};
      } elsif ($c == 7) {
        $sgr->{reverse} = 7;
      } elsif ($c == 27) {
        delete $sgr->{reverse};
      } elsif ($c == 9) {
        $sgr->{strike} = 9;
      } elsif ($c == 29) {
        delete $sgr->{strike};
      } elsif (($c >= 30 && $c <= 37) || ($c >= 90 && $c <= 97)) {
        $sgr->{fg} = $c;
      } elsif ($c == 38 && @p) {
        if ($p[0] == 5 && @p >= 2) {
          $sgr->{fg} = join(';', $c, shift(@p), shift(@p));
        } elsif ($p[0] == 2 && @p >= 4) {
          $sgr->{fg} = join(';', $c, 
                                 shift(@p), 
                                 shift(@p), 
                                 shift(@p), 
                                 shift(@p)
          );
        }
      } elsif ($c == 39) {
        delete $sgr->{fg};
      } elsif (($c >= 40 && $c <= 47) || ($c >= 100 && $c <= 107)) {
        $sgr->{bg} = $c;
      } elsif ($c == 48 && @p) {
        if ($p[0] == 5 && @p >= 2) {
          $sgr->{bg} = join(';', $c, shift(@p), shift(@p));
        } elsif ($p[0] == 2 && @p >= 4) {
          $sgr->{bg} = join(';', $c, 
                                 shift(@p), 
                                 shift(@p), 
                                 shift(@p), 
                                 shift(@p)
          );
        }
      } elsif ($c == 49) {
        delete $sgr->{bg};
      }
    }
  }
}

sub sgr_open {
  my ($sgr) = @_;
  my @codes = map { $sgr->{$_} } grep { defined $sgr->{$_} }
              qw(intensity italic underline reverse strike fg bg);
  return @codes ? "\e[" . join(';', @codes) . "m" : '';
}

sub sgr_close {
  my ($sgr) = @_;
  my %off = (intensity => 22, italic => 23, underline => 24,
             reverse => 27, strike => 29, fg => 39, bg => 49);
  my @codes = map { $off{$_} } grep { defined $sgr->{$_} }
              qw(intensity italic underline reverse strike fg bg);
  return @codes ? "\e[" . join(';', @codes) . "m" : '';
}

# line break ANSI text intentionally on $max_width.
# (with first and followup prefix)
sub wrap_ansi {
  my ($text, $max_width, $first_prefix, $cont_prefix, $hard_break) = @_;
  $first_prefix //= '';
  $cont_prefix  //= '';
  $hard_break   //= 0;

  return ($first_prefix) if $text eq '';

  my @tokens = grep { length $_ } split /([ \t]+)/, $text;
  my @lines;
  my $prefix     = $first_prefix;
  my $pref_w     = vis_len($prefix);
  my $cur        = '';
  my $cur_w      = 0;
  my $pending_ws = '';
  my $pending_w  = 0;
  my %sgr;

  my $flush_line = sub {
                        push @lines, $prefix . $cur . sgr_close(\%sgr);
                        $prefix = $cont_prefix;
                        $pref_w = vis_len($prefix);
                        $cur    = sgr_open(\%sgr);
                        $cur_w  = 0;
  };

  for my $tok (@tokens) {
    if ($tok =~ /^[ \t]+$/) {
      if ($cur_w > 0) {
        $pending_ws .= $tok;
        $pending_w  += length($tok);
      }
      next;
    }

    my $tok_w = vis_len($tok);
    my $limit = $max_width - $pref_w;
    $limit = 1 if $limit < 1;

    if ($cur_w > 0 && $cur_w + $pending_w + $tok_w > $limit) {
            $flush_line->();
            $pending_ws = '';
            $pending_w  = 0;
            $limit = $max_width - $pref_w;
            $limit = 1 if $limit < 1;
    }

    # line break overly long single words forced (e.g. in tables
    if ($hard_break && $tok_w > $limit) {
      if ($cur_w > 0) {
          $cur   .= $pending_ws;
          $cur_w += $pending_w;
          $pending_ws = '';
          $pending_w  = 0;
      }
      while ($tok =~ /(\e\[[0-9;]*m)|(\X)/g) {
        if (defined $1) {
                         $cur .= $1;
                         update_sgr(\%sgr, $1);
        } else {
          my $g  = $2;
          my $gw = vis_len($g);
          if ($cur_w > 0 && $cur_w + $gw > $limit) {
              $flush_line->();
              $limit = $max_width - $pref_w;
              $limit = 1 if $limit < 1;
          }
          $cur   .= $g;
          $cur_w += $gw;
        }
      }
      next;
    }

    if ($cur_w > 0) {
        $cur   .= $pending_ws;
        $cur_w += $pending_w;
    }
    $pending_ws = '';
    $pending_w  = 0;

    $cur   .= $tok;
    $cur_w += $tok_w;
    update_sgr(\%sgr, $tok);
  }

  push @lines, $prefix . $cur if $cur_w > 0 || !@lines;
  return @lines;
}

# Inline-Markdown cleanup (used for normal AND table cells)
sub format_inline {
  my ($s) = @_;

  # 1- Save inline code (incl. multi backtiks like ``a `b` c``)
  my @code;
  $s =~ s/(?<!`)(`+)(?!`)(.+?)(?<!`)\1(?!`)/
     push @code, $2; "\x{FFF0}" . $#code . "\x{FFF1}"
  /ge;

  # 2. protect backslash-escapes outside of code-spans
  my @esc;
  $s =~ s/\\([\\`*_{}\[\]()#+\-.!|>~])/
     push @esc, $1; "\x{FFF2}" . $#esc . "\x{FFF3}"
  /ge;

  # 3. pictures & links (supports nested brackets in url)
  #    visual Links e.g.: $1 eq $2 ? "\e[34m$1\e[39m" : "$1 (\e[34m$2\e[39m)"
  $s =~ s/!\[([^\]]*)\]\(((?:[^()\s]|\([^)]*\))*)\)/$1/g;
  $s =~ s/\[([^\]]+)\]\(((?:[^()\s]|\([^)]*\))+)\)/$1 eq $2 ? $1 : "$1 ($2)"
  /ge;

  # 4. bold, italic, strikethrough
  # hint; use specific reset codes  (\e[22m, \e[23m, \e[29m)
  # to make sure outer colors (headers, quotes) remain avctive.

  # **word**  = ANSI bold: \e[1m$1\e[22m
  #$s =~ s/\*\*(?=\S)(.+?)(?<=\S)\*\*/$1/g;
  $s =~ s/\*\*(?=\S)(.+?)(?<=\S)\*\*/\e[1m$1\e[22m/g;

  # __word__ = ANSI bold: \e[1m$1\e[22m
  #$s =~ s/(?<!\w)__(?=\S)(.+?)(?<=\S)__(?!\w)/$1/g;
  $s =~ s/(?<!\w)__(?=\S)(.+?)(?<=\S)__(?!\w)/\e[1m$1\e[22m/g; 

  # *word* = ANSI italic: \e[3m$1\e[23m
  #$s =~ s/\*(?=\S)(.+?)(?<=\S)\*/$1/g;
  $s =~ s/\*(?=\S)(.+?)(?<=\S)\*/\e[3m$1\e[23m/g;

  # _word_ = ANSI italic: \e[3m$1\e[23m
  #$s =~ s/(?<!\w)_(?=\S)(.+?)(?<=\S)_(?!\w)/$1/g;
  $s =~ s/(?<!\w)_(?=\S)(.+?)(?<=\S)_(?!\w)/\e[3m$1\e[23m/g;

  # ~~word~~ = ANSI strikethrough: \e[9m$1\e[29m
  #$s =~ s/~~(?=\S)(.+?)(?<=\S)~~/$1/g;
  $s =~ s/~~(?=\S)(.+?)(?<=\S)~~/\e[9m$1\e[29m/g;

  # 5.restore Escapes and Inline-Code 
  $s =~ s/\x{FFF2}(\d+)\x{FFF3}/$esc[$1]/g;
  # Optik Inline-Code: Cyan (\e[36m ... \e[39m); no color $code[$1]
  #$s =~ s/\x{FFF0}(\d+)\x{FFF1}/\e[36m$code[$1]\e[39m/g;
  $s =~ s/\x{FFF0}(\d+)\x{FFF1}/$code[$1]/g;

  return $s;
}

# process common markdown line (outside codeblocks and tables)
sub process_line {
  my ($line) = @_;

  # Dividers (---, ***, ___, incl. spaces) removal
  # visial-alternative: print "\e[90m" . ('─' x 40) . "\e[39m\n"; return;
  return if $line =~ /^\s*([-*_])(?:\s*\1){2,}\s*$/;

  # process block-markdown & optical formatting
  # (format_inline intentionally uses $1, so ANSI codes dont
  #  block wordborder recognition like _itcalic_ 

  # the first three header bold+underlined
  if ($line =~ /^#{1,3}\s+(.*)/) {
    # Optik header. Here bold (\e[1m...\e[22m)
    # e.g. bold/yellow: "\e[1;33m" . format_inline($1) . "\e[22;39m"
    # underline \e[4m\e[24m
    my ($pre, $post) = ("\e[1;4m", "\e[22;24m");
    for my $wline (wrap_ansi(format_inline($1), $term_width, '', '')) {
      print "$pre$wline$post\n";
    }
  # the other three header underlined
  } elsif ($line =~ /^#{4,6}\s+(.*)/) {
    my ($pre, $post) = ("\e[4m", "\e[24m");
    for my $wline (wrap_ansi(format_inline($1), $term_width, '', '')) {
      print "$pre$wline$post\n";
    }
    
  } elsif ($line =~ /^(?:>\s?)+(.*)/) {
    # Optik quoted: here ' > ' as prefix
    # z.B. Grau mit Balken: "\e[90m| " . format_inline($1) . "\e[39m"
    my ($q_pre, $q_post) = (" > ", "");
    my $inner = $1;
    my ($l_first, $l_cont) = ('', '');
    if ($inner =~ s/^(\s*)[*+-]\s+//) {
            $l_first = "$1- ";
            $l_first .= $1 if $inner =~ s/^(\[[ xX]\]\s+)//;
            $l_cont  = ' ' x vis_len($l_first);
    } elsif ($inner =~ s/^(\s*\d+[.)]\s+)//) {
            $l_first = $1;
            $l_cont  = ' ' x vis_len($l_first);
    }
    my $avail = $term_width - vis_len($q_pre);
    $avail = 1 if $avail < 1;
    # yepp, very weird line wrapping here ;)
    for my $wline (
                    wrap_ansi(format_inline($inner), $avail, $l_first, $l_cont)
                  ) {
      print "$q_pre$wline$q_post\n";
    }
  } elsif ($line =~ /^(\s*)[*+-]\s+(.*)$/) {
    # listpoints (* or +): here '-' unified
    # e.G. colored dot: "$1\e[33m•\e[39m "
    my $bullet = "$1- ";
    my $text   = $2;
    if ($text =~ s/^(\[[ xX]\]\s+)//) {
      $bullet .= $1;
    }
    my $indent = ' ' x vis_len($bullet);
    for my $wline (
                wrap_ansi(format_inline($text), $term_width, $bullet, $indent)
                  ) {
      print "$wline\n";
    }
  } elsif ($line =~ /^(\s*\d+[.)]\s+)(.*)$/) {
    my $prefix = $1;
    my $indent = ' ' x vis_len($prefix);
    for my $wline (
               wrap_ansi(format_inline($2), $term_width, $prefix, $indent)) {
      print "$wline\n";
    }
  } elsif ($line =~ /^(\s+)(.*)$/) {
    my $indent = $1;
    for my $wline (
                wrap_ansi(format_inline($2), $term_width, $indent, $indent)) {
      print "$wline\n";
    }
  } else {
    for my $wline (wrap_ansi(format_inline($line), $term_width, '', '')) {
      print "$wline\n";
    }
  }
}

# decon table rows into cells
sub parse_row {
  my ($line) = @_;
  $line =~ s/^\s+|\s+$//g;   # line start/-end trim
  $line =~ s/^\|//;          # remove leading pipe
  $line =~ s/(?<!\\)\|$//;   # eventually (non-escapet) Pipe removal
  my @cells = split /(?<!\\)\|/, $line, -1;# divide at non-escapet '|'
  for (@cells) {
    s/^\s+|\s+$//g;                      # Trim spaces in cells
    s/\\\|/|/g;                          # '\|' re-convert to '|'
  }
  return @cells;
}

# Analyze accumulated table rows and present concisely
sub flush_table {
  while (@table) {
    if (@table < 2) {
      process_line(shift @table);
      next;
    }

    my @hdr = parse_row($table[0]);
    my @sep = parse_row($table[1]);

    # validate if a real GFM table begins
    my $is_gfm = $table[1] =~ /\|/
                  && @sep > 0
                  && @hdr == @sep
                  && !(grep { !/^:?-{1,}:?$/ } @sep);

    # Parse preceding text lines one by one with '|' to preserve 
    # the integrity of following tables.
    if (!$is_gfm) {
      process_line(shift @table);
      next;
    }

    # Determine GFM alignment per column (left, center, right).
    my @align = map { /^:-+:$/ ? 'c' : /-+:$/ ? 'r' : 'l' } @sep;
    my @width = (0) x scalar(@sep);
    my @rows;

    for my $i (0 .. $#table) {
      next if $i == 1; # Skip the GFM separator line (will be redrawn below)
      my @cells = parse_row($table[$i]);
      my @formatted;
      for my $c (0 .. $#sep) {
        my $cell = format_inline($cells[$c] // '');
        my $w    = vis_len($cell);
        $width[$c] = $w if $w > $width[$c];
        push @formatted, $cell;
      }
      push @rows, \@formatted;
    }

    # Shrink wide tables (prioritizing widest columns) to fit 
    # the terminal width.
    my $sep_w   = 3; # Breite von ' | '
    my $total_w = $sep_w * (@sep - 1);
    $total_w   += $_ for @width;
    if ($total_w > $term_width && @sep > 0) {
      my $avail = $term_width - $sep_w * (@sep - 1);
      if ($avail >= @sep * 3) {
        my $sum = 0;
        $sum += $_ for @width;
        while ($sum > $avail) {
          my $max_i = 0;
          for my $c (1 .. $#width) {
            $max_i = $c if $width[$c] > $width[$max_i];
          }
          last if $width[$max_i] <= 3;
          $width[$max_i]--;
          $sum--;
        }
      }
    }

    # Render table seamlessly
    for my $r (0 .. $#rows) {
      my @wrapped;
      my $max_lines = 1;
      for my $c (0 .. $#sep) {
        my @cl = wrap_ansi($rows[$r][$c], $width[$c], '', '', 1);
        $max_lines = @cl if @cl > $max_lines;
        $wrapped[$c] = \@cl;
      }

      for my $l (0 .. $max_lines - 1) {
        my @out;
        for my $c (0 .. $#sep) {
          my $cell = $wrapped[$c][$l] // '';
          my $pad  = $width[$c] - vis_len($cell);
          $pad     = 0 if $pad < 0;
          my $al   = $align[$c];
          if ($al eq 'r') {
            push @out, (' ' x $pad) . $cell;
          } elsif ($al eq 'c') {
            my $left = int($pad / 2);
            push @out, (' ' x $left) . $cell . (' ' x ($pad - $left));
          } else {
            push @out, $cell . (' ' x $pad);
          }
        }
        # Optik column divider: e.g. ' | ' or Box-Drawing ' │ '
        my $out_line = join(' | ', @out);
        if ($r == 0) {
          # visual Table-Header: e.g. "\e[1m$out_line\e[22m\n"
          print "$out_line\n";
        } else {
          print "$out_line\n";
        }
      }

      if ($r == 0) {
      # styke Table divider linie: e.g.
      #  "\e[90m" . join('-+-', map { '-' x $_ } @width) . "\e[39m\n"
        print join('-+-', map { '-' x $_ } @width) . "\n";
      }
    }

    @table = ();
  }
}

# --- Main loop (works wiht pipe via STDIN and with filename as argument ---
#
while (my $line = <>) {
  $line =~ s/\r?\n$//;

  # Codeblock-Start (```Without additional backticks in the info line, or ~~~)
  if (!defined $fence && $line =~ /^\s*(?:(`{3,})[^`]*|(~{3,}).*)$/) {
    flush_table() if @table;
    $fence = $1 // $2;
    # Style Codeblock-Start-Divider (Test)
    print "\e[1m...\e[0m\n";
    next;
  }

  # Inside a codeblock
  if (defined $fence) {
    my $trimmed = $line;
    $trimmed =~ s/^\s+|\s+$//g;
    my $fchar = substr($fence, 0, 1);
    if ($trimmed =~ /^\Q$fchar\E+$/ && length($trimmed) >= length($fence)) {
      # Style Codeblock-End-Divider (Test)
      print "\e[1m...\e[0m\n";
      undef $fence;
      next;
    }
    # style codeblock content: here Cyan (\e[36m...\e[0m); 
    # no color: print "$line\n";
    #print "\e[36m$line\e[0m\n";
    print "$line\n";
    next;
  }

  # buffer possible table rows. (header and quotes interrupt tables
  if ($line =~ /\|/ && $line !~ /^\s*(?:#{1,6}\s|>)/) {
    push @table, $line;
    next;
  }

  flush_table() if @table;
  process_line($line);
}

# If the document ends with a table
flush_table() if @table;

# Thats all folks
exit
