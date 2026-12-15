package FreeScore::Forms::FreeStyle::UFS;
use strict;
use warnings;
use JSON::XS;

my @headers = qw( state current judges round description );
my @rounds = qw( prelim semfin finals );
my %round_index = map { $rounds[$_] => $_ } 0 .. $#rounds;
my @technical = qw( mft1 mft2 mft3 mft4 mft5 basic );
my @presentation = qw( creativity harmony energy music );
my %derived = map { $_ => 1 } qw( athletes file path name ring order pending placements );
my %athlete_fields = map { $_ => 1 } qw( name info id scores adjusted original complete );
my $json = JSON::XS->new->canonical->allow_nonref;

sub decode {
	my ($contents, $file) = @_;
	my $data = { athletes => [], order => {} };
	my ($section, $first_round, $athlete, $line);
	my %ids_by_name;
	my $fail = sub { die "UFS read error in '$file' at line $line: $_[0]\n"; };
	my $parse_json = sub {
		my ($value) = @_;
		my $decoded = eval { $json->decode( $value ) };
		$fail->("invalid JSON value: $@") if $@;
		return $decoded;
	};

	my $apply_athlete_fields = sub {
		my ($target, $fields) = @_;
		for my $key (keys %$fields) {
			$fail->("invalid or duplicate athlete field '$key'") if $athlete_fields{$key} || exists $target->{$key};
			$target->{$key} = $fields->{$key};
		}
	};

	for my $row (split /\r?\n/, $contents) {
		++$line;
		next if $row =~ /^\s*$/ || $row =~ /^#\s*[-=]+\s*$/;
		if ($row =~ /^#\s+(\w+)=(.*)$/) {
			my ($key, $value) = ($1, $2);
			$fail->("duplicate or misplaced header '$key'") if defined $section || exists $data->{$key} && !$derived{$key};
			next if $derived{$key};
			my $quoted = $value =~ /^"/;
			my $structured = $key !~ /^(?:description|round|state)$/ && $value =~ /^(?:[\[{]|null$|true$|false$)/;
			$data->{$key} = $quoted || $structured ? $parse_json->($value) : $value;
		} elsif ($row =~ /^#\s+(prelim|semfin|finals)\s*$/) {
			my $round = $1;
			$fail->("duplicate round '$round'") if exists $data->{order}{$round};
			$fail->("round '$round' is out of sequence") if defined $section && $round_index{$round} < $round_index{$section};
			$first_round //= $round;
			$section = $round;
			$athlete = undef;
			$data->{order}{$section} = [];
		} elsif ($row =~ /^#/) {
			$fail->("unknown header or round section '$row'");
		} elsif ($row =~ /^\t/) {
			$fail->('athlete detail before athlete row') unless $athlete;
			my (undef, $round, $judge, @fields) = split /\t/, $row, -1;
			$fail->('invalid score row') unless defined $judge && grep { $_ eq $round } @rounds;
			$fail->('invalid judge or score column count') unless $judge =~ /^(?:r|j[1-9][0-9]*)$/ && @fields == 11;
			my $slot = $judge eq 'r' ? 0 : substr($judge, 1);
			$fail->("judge '$judge' exceeds panel size") if defined $data->{judges} && $slot >= $data->{judges};
			$fail->("duplicate score for $round $judge") if defined $athlete->{scores}{$round}[$slot];
			my $deductions = $parse_json->(pop @fields);
			$fail->('expected a deductions object') unless ref $deductions eq 'HASH';
			for my $value (@fields) {
				$fail->("invalid score '$value'") unless $value =~ /^-?[0-9]+(?:\.[0-9]+)?(?:e[+-]?[0-9]+)?$/i;
			}
			my (%technical, %presentation);
			@technical{@technical} = splice @fields, 0, scalar @technical;
			@presentation{@presentation} = @fields;
			$athlete->{scores}{$round}[$slot] = {
				technical => \%technical, presentation => \%presentation, deductions => $deductions
			};
		} else {
			$fail->('expected a round section') unless defined $section;
			my ($name, $metadata, @extra) = split /\t/, $row, -1;
			$fail->('invalid athlete row') if !length($name) || @extra;
			$name = $parse_json->($name) if $name =~ /^"/;
			$fail->('invalid athlete name') if !defined($name) || ref($name) || !length($name);
			my $fields = defined $metadata && length $metadata ? $parse_json->($metadata) : {};
			$fail->('expected an athlete metadata object') unless ref $fields eq 'HASH';
			my $id = $ids_by_name{$name};
			if (!defined $id) {
				$fail->("athlete '$name' is missing from the first round '$first_round'") if $section ne $first_round;
				$id = $ids_by_name{$name} = @{$data->{athletes}};
				# Earlier files put the info object itself in this column.
				my $record = { id => $id, name => $name, info => $fields };
				if (ref $fields->{info} eq 'HASH') {
					$record->{info} = delete $fields->{info};
					$apply_athlete_fields->($record, $fields);
				}
				push @{$data->{athletes}}, $record;
			}
			$athlete = $data->{athletes}[$id];
			$fail->("duplicate athlete '$name' in $section") if grep { $_ == $id } @{$data->{order}{$section}};
			push @{$data->{order}{$section}}, $id;
		}
	}
	$fail->('missing or invalid round header') unless defined $data->{round} && grep { $_ eq $data->{round} } @rounds;
	for my $key (qw( current judges )) {
		$fail->("invalid $key header") if exists $data->{$key} && ($data->{$key} !~ /^\d+$/ || ($key eq 'judges' && !$data->{$key}));
	}
	$fail->('missing description header') unless defined $data->{description} && !ref $data->{description};
	$fail->("missing section for active round '$data->{round}'") unless exists $data->{order}{$data->{round}};
	return $data;
}

sub encode {
	my ($data) = @_;
	my $athletes = $data->{athletes};
	my %order = %{$data->{order} || {}};
	my $active = $data->{round};
	die "UFS write error: missing or invalid active round\n" unless defined $active && exists $round_index{$active};
	$order{$active} = [0 .. $#$athletes] unless keys %order;
	die "UFS write error: missing section for active round '$active'\n" unless exists $order{$active};
	for my $round (keys %order) {
		die "UFS write error: invalid order for '$round'\n" unless exists $round_index{$round} && ref $order{$round} eq 'ARRAY';
	}
	my @sections = grep { exists $order{$_} } @rounds;
	my $first_round = $sections[0];
	my %membership;
	for my $section (@sections) {
		for my $id (@{$order{$section}}) {
			die "UFS write error: invalid athlete index in '$section'\n"
				unless defined $id && $id =~ /^(?:0|[1-9][0-9]*)$/ && $id <= $#$athletes;
			die "UFS write error: duplicate athlete index '$id' in '$section'\n"
				if $membership{$id}{$section}++;
			die "UFS write error: athlete '$athletes->[$id]{name}' is missing from the first round '$first_round'\n"
				unless $membership{$id}{$first_round};
		}
	}
	for my $id (0 .. $#$athletes) {
		die "UFS write error: athlete '$athletes->[$id]{name}' is missing from the first round '$first_round'\n"
			unless $membership{$id}{$first_round};
	}
	my %names;
	for my $athlete (@$athletes) {
		my $name = $athlete->{name};
		die "UFS write error: duplicate athlete name '$name'\n" if $names{$name}++;
	}
	my %ids;
	@ids{@{$order{$first_round}}} = (0 .. $#$athletes);
	my %header = map { $_ => $data->{$_} } grep { !$derived{$_} } keys %$data;
	$header{current} = $ids{$data->{current} // 0} // 0;
	my @extra_headers = grep { my $key = $_; !grep { $_ eq $key } @headers } sort keys %header;
	my @lines;
	for my $key (@headers, @extra_headers) {
		next unless defined $header{$key};
		my $value = $header{$key};
		my $plain = $key =~ /^(?:description|round|state)$/ && $value !~ /^"/ && $value !~ /[\r\n\t]/;
		push @lines, "# $key=" . ($plain ? $value : $json->encode($value));
	}
	for my $section (@sections) {
		push @lines, '# ============================================================', "# $section",
			'# ============================================================';
		for my $id (@{$order{$section}}) {
			my $athlete = $athletes->[$id];
			my $name = $athlete->{name};
			my $label = $name =~ /^(?:#|"|\s)|[\t\r\n]/ ? $json->encode($name) : $name;
			my $first = $section eq $first_round;
			my @row = ($label);
			if ($first) {
				my %fields = map { $_ => $athlete->{$_} } grep { !$athlete_fields{$_} } keys %$athlete;
				$fields{info} = $athlete->{info} || {};
				push @row, $json->encode(\%fields) if keys %fields > 1 || keys %{$fields{info}};
			}
			push @lines, join "\t", @row;
			for my $round (@rounds) {
				next unless $round eq $section || ($first && !$membership{$id}{$round});
				my $scores = $athlete->{scores}{$round} || [];
				for my $slot (0 .. $#$scores) {
					my $score = $scores->[$slot] or next;
					push @lines, join "\t", '', $round, ($slot ? "j$slot" : 'r'),
						(map { $score->{technical}{$_} // 0 } @technical),
						(map { $score->{presentation}{$_} // 0 } @presentation),
						$json->encode($score->{deductions} || {});
				}
			}
		}
	}
	return join("\n", @lines) . "\n";
}

1;
