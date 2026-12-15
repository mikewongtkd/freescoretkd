package FreeScore::Forms::FreeStyle::Division;
use FreeScore;
use FreeScore::Forms::Division;
use JSON::XS;
use List::Util qw( min reduce shuffle );
use List::MoreUtils qw( all first_index last_index minmax part );
use Data::Structure::Util qw( unbless );
use File::Slurp qw( read_file );
use Scalar::Util qw( looks_like_number );
use Math::Utils qw( ceil );
use POSIX qw( isfinite );
use base qw( FreeScore::Forms::Division Clone );
use Data::Dumper;

my %score_fields = (
	technical    => [qw( mft1 mft2 mft3 mft4 mft5 basic )],
	presentation => [qw( creativity harmony energy music )],
);
my %decision_rank = ( withdraw => 1, disqualify => 2 );

# ============================================================
# File format is specified as follows:
# ============================================================
#
# +- athletes[]
#    +- name
#    +- info
#    +- adjusted
#    +- original
#    +- decision
#    +- complete
#    +- penalty
#       +- round{}
#          +- time
#          +- bounds
#          +- restart
#          +- misconduct
#    +- scores
#       +- round{}
#          +- technical
#             +- side kick
#             +- front kicks
#             +- spin kick
#             +- consecutive
#             +- acrobatic
#             +- basic movements
#          +- presentation
#             +- creativity
#             +- harmony
#             +- energy
#             +- music
#          +- deductions
#             +- stances{}
#             +- major
#             +- minor
# +- current
# +- file
# +- judges
# +- name
# +- pending
# +- placements
# +- places
# +- state
# ------------------------------------------------------------

# ============================================================
sub assign {
# ============================================================
	my $self       = shift;
	my $i          = shift;
	my $round      = shift;

	# Do nothing if athlete is already assigned to the round
	return if( any { $_ == $i } @{ $self->{ order }{ $round }});
	push @{ $self->{ order }{ $round }}, $i;
}

# ============================================================
sub autopilot {
# ============================================================
	my $self  = shift;
	my $state = shift;
	
	if( defined $state ) {
		if( $state eq 'off' ) { delete $self->{ autopilot }; } else { $self->{ autopilot } = $state; }
	}

	return $self->{ autopilot } if exists $self->{ autopilot };
	return undef;
}

# ============================================================
sub current_athlete {
# ============================================================
	my $self    = shift;
	my $i       = $self->{ current };
	my $athlete = $self->{ athletes }[ $i ];

	return $athlete;
}

# ============================================================
sub edit_athletes {
# ============================================================
	my $self     = shift;
	my $edits    = shift;
	my $athletes = [];
	foreach my $i ( 0 .. $#$edits ) {
		my $edit  = $edits->[ $i ];
		my $j     = $edit->{ order };
		my $found = $j > 0 && $j < @{ $self->{ athletes }} ? $self->{ athletes }[ $j ] : undef;
		my $entry = $found ? $found : {};

		$entry->{ name } = $edit->{ name };
		push @$athletes, $entry;
	};
	$self->{ athletes } = $athletes;
}

# ============================================================
sub read {
# ============================================================
	my $self = shift;
	my $json = new JSON::XS();

	my $contents  = read_file( $self->{ file } ) or die "Database Read Error: Can't read '$self->{ file }' $!";
	my $data      = bless $json->decode( $contents ), 'FreeScore::Forms::FreeStyle::Division';
	_normalize_presentation_scores( $data );
	$self->{ $_ } = $data->{ $_ } foreach (keys %$data);

	$self->{ current } ||= 0;
	$self->{ judges }  ||= 5; # Default value
	$self->{ places }  ||= [ { place => 1, medals => 1 }, { place => 2, medals => 1 }, { place => 3, medals => 2 } ];
	$self->{ state }   ||= 'score';
	$self->{ file }    = $self->{ file };
	$self->{ path }    = $self->{ file }; $self->{ path } =~ s/\/.*$//;

	foreach my $i ( 0 .. $#{ $self->{ athletes }}) {
		my $athlete = $self->{ athletes }[ $i ];
		$athlete->{ id } = $i;
	}

	$self->update();
}

# ============================================================
sub calculate_placements {
# ============================================================
	my $self     = shift;
	my $athletes = $self->{ athletes };
	my $round    = $self->{ round } or return;

	my ($pending, $complete) = part { $athletes->[ $_ ]{ complete }{ $round } ? 1 : 0 } @{ $self->{ order }{ $round }};

	my $placements = [ sort { 
		my $i = $athletes->[ $a ];
		my $j = $athletes->[ $b ];
		my $i_decision = $decision_rank{ $i->{ decision }{ $round } // '' } || 0;
		my $j_decision = $decision_rank{ $j->{ decision }{ $round } // '' } || 0;
		return $i_decision <=> $j_decision if $i_decision || $j_decision;

		my $i_adj = $i->{ adjusted }{ $round };
		my $i_ori = $i->{ original }{ $round };
		my $j_adj = $j->{ adjusted }{ $round };
		my $j_ori = $j->{ original }{ $round };

		my $i_adj_total      = 0.0 + sprintf( "%.2f", $i_adj->{ total });
		my $i_adj_technical  = 0.0 + sprintf( "%.2f", $i_adj->{ technical });
		my $i_ori_total      = 0.0 + sprintf( "%.2f", $i_ori->{ total });

		my $j_adj_total      = 0.0 + sprintf( "%.2f", $j_adj->{ total });
		my $j_adj_technical  = 0.0 + sprintf( "%.2f", $j_adj->{ technical });
		my $j_ori_total      = 0.0 + sprintf( "%.2f", $j_ori->{ total });

		my $adjusted_total     = $j_adj_total     <=> $i_adj_total;
		my $adjusted_technical = $j_adj_technical <=> $i_adj_technical;
		my $original_total     = $j_ori_total     <=> $i_ori_total;

		$adjusted_total || $adjusted_technical || $original_total;
	} @{ $complete || [] } ];

	$self->{ placements } = {} if not exists $self->{ placements };
	$self->{ pending }    = {} if not exists $self->{ pending };

	$self->{ placements }{ $round } = $placements;
	$self->{ pending }{ $round }    = $pending;
}

# ============================================================
sub calculate_round {
# ============================================================
	my $self     = shift;
	my $athletes = $self->{ athletes };

	# ===== CALCULATE CURRENT ROUND
	if( ! exists $self->{ round } || ! defined $self->{ round } ) {
		my $n = int( @$athletes );
		if    ( $n <= 8  ) { $self->{ round } = 'finals'; }
		elsif ( $n <= 20 ) { $self->{ round } = 'semfin'; }
		else               { $self->{ round } = 'prelim'; }
	}

	# ===== CALCULATE ORDER
	my $round      = $self->{ round } or return;
	my $order      = $self->{ order } || {};
	my $placements = $self->{ placements };
	if( ! exists $order->{ $round } || ! defined $order->{ $round } || @{$order->{ $round }} == 0 ) {
		if      ( $round eq 'prelim' ) { 
			$order->{ $round } = [( 0 .. $#$athletes )]; 

		} elsif ( $round eq 'semfin' ) { 

			# Advance athletes from previous round
			if( exists $order->{ 'prelim' } && ref( $order->{ 'prelim' }) eq 'ARRAY' && @{ $order->{ 'prelim' }} ) {
				my @eligible       = _eligible_to_advance( $self->{ athletes }, $placements->{ 'prelim' }, 'prelim' );
				my $n              = ceil( int( @eligible )/2 ); # Advance the top half of division, rounded up
				@eligible          = splice( @eligible, 0, $n );
				$order->{ $round } = [ shuffle( @eligible ) ];

			# Starting round
			} else {
				$order->{ $round } = [( 0 .. $#$athletes )];
			}

		}  elsif ( $round eq 'finals' ) {

			# Advance athletes from previous round
			if( exists $order->{ 'semfin' } && ref( $order->{ 'semfin' }) eq 'ARRAY' && @{ $order->{ 'semfin' }} ) {
				my @eligible       = _eligible_to_advance( $self->{ athletes }, $placements->{ 'semfin' }, 'semfin' );
				@eligible          = splice( @eligible, 0, 8 );
				$order->{ $round } = [ reverse @eligible ];

			# Starting round
			} else {
				$order->{ $round } = [( 0 .. $#$athletes )];
			}
		}
	}
	$self->{ order } = $order;
}

# ============================================================
sub _judge_score_complete {
# ============================================================
	my ($score) = @_;
	return 0 unless ref $score eq 'HASH';
	foreach my $category (keys %score_fields) {
		my $values = $score->{ $category };
		return 0 unless ref $values eq 'HASH';
		foreach my $field (@{ $score_fields{ $category }}) {
			my $value = $values->{ $field };
			return 0 unless defined( $value ) && !ref( $value ) && looks_like_number( $value ) && isfinite( $value );
		}
	}
	return 1;
}

# ============================================================
sub calculate_scores {
# ============================================================
	my $self  = shift;
	my $k     = $self->{ judges };
	my $n     = $k <= 3 ? $k : $k - 2;
	my $round = $self->{ round } or return;

	foreach my $athlete (@{$self->{ athletes }}) {
		my $scores    = $athlete->{ scores }{ $round } || [];
		my $original  = $athlete->{ original }{ $round }  = { presentation => 0.0, technical => 0.0, minor => 0.0, major => 0.0 };
		my $adjusted  = $athlete->{ adjusted }{ $round }  = { presentation => 0.0, technical => 0.0, minor => 0.0, major => 0.0 };
		my $penalties = reduce { $athlete->{ penalty }{ $round } } (qw( time bounds restart ));
		my $decision  = exists $athlete->{ decision } && exists $athlete->{ decision }{ $round } ? $athlete->{ decision }{ $round } : '';

		# A decision completes the round without a numerical result.
		my $decided = $decision_rank{ $decision };
		my $scored  = @$scores == $k && all { _judge_score_complete( $_ ) } @$scores;
		if( $scored || $decided ) {
			$athlete->{ complete }{ $round } = 1;
		} else {
			delete $athlete->{ complete }{ $round };
		}
		next if $decided || !$scored;

		foreach my $score (@$scores) {
			foreach my $category (qw( presentation technical )) {
				my $subtotal = 0.0;
				$subtotal += $score->{ $category }{ $_ } foreach (sort keys %{ $score->{ $category }});
				$original->{ $category } += $subtotal;
			}
			$original->{ technical } -= ($score->{ deductions }{ major } + $score->{ deductions }{ minor });
		}
		$original->{ total } = ($original->{ technical } + $original->{ presentation });

		# ===== LEAVE SCORES AS THEY ARE FOR SMALL COURTS (3 JUDGES)
		if( $n == $k ) { 
			foreach (qw( presentation technical total )) {
				$adjusted->{ $_ } = 0.0 + sprintf( "%.2f", ($original->{ $_ } / $n));
			}

		# ===== ADJUST SCORES FOR LARGER COURTS
		} else { 
			($adjusted->{ $_ }, $adjusted->{ min }{ $_ }, $adjusted->{ max }{ $_ }) = _drop_hilo( $scores, $_, $n ) foreach (qw( presentation technical ));
			$adjusted->{ total } = ($adjusted->{ technical } + $adjusted->{ presentation });
		}
	}
}

# ============================================================
sub from_json {
# ============================================================
#** @method ( json_division_data )
#   @brief  Class method that returns an instance using the given JSON division data
#   Call as my $division = FreeScore::Forms::FreeStyle->from_json( $json )
#*
	my $class = shift;
	my $data  = shift;
	_normalize_presentation_scores( $data );
	return bless $data, $class;
}

# ============================================================
sub get_only {
# ============================================================
#** @method ( judge_index )
#   @brief Erases all scores except the given judge; used prior to sending updates to a judge
#*
	my $self  = shift;
	my $judge = shift;
	my $clone = $self->clone();
	my $round = $clone->{ round } or return;

	foreach my $athlete (@{ $clone->{ athletes }}) {
		foreach my $score ( qw( scores original adjusted )) {
			$athlete->{ $score } = { $round => $athlete->{ $score }{ $round } }; # Prune all but the current round
		}
	}
	return $clone;
}

# ============================================================
sub navigate {
# ============================================================
	my $self   = shift;
	my $object = shift;
	my $i      = shift;

	local $_ = $object;
	if( /^athlete$/ ) {
		return unless $i >= 0 && $i < @{$self->{ athletes }};
		$self->{ current } = int( $i );
		return $self->current_athlete();
	}

	return;
}

# ============================================================
sub next_athlete {
# ============================================================
#** @method ()
#   @brief Navigates the division to the next athlete; will wrap-around from the last to the first
#*
	my $self     = shift;
	my $i        = $self->{ current };
	my $round    = $self->{ round };
	my $order    = $self->{ order }{ $round };
	my $j        = first_index { $_ == $i } @$order;

	$self->{ state }   = 'score';
	$self->{ current } = $j < $#$order ? $order->[ $j + 1 ] : $order->[ 0 ];
	return $self->current_athlete();
}

# ============================================================
sub next_available_athlete {
# ============================================================
#** @method ()
#   @brief Navigates the division to the next athlete that needs a score and has not been withdrawn or disqualified
#*
	my $self  = shift;
	my $round = $self->{ round };
	my $order = $self->{ order }{ $round };

	for( my $i = 0; $i < $#$order; $i++ ) {
		my $athlete = $self->next_athlete();
		my $available = ! $athlete->{ complete }{ $round };
		last if $available;
	}
	return $self->current_athlete();
}

# ============================================================
sub next_round {
# ============================================================
	my $self   = shift;
	my $round  = $self->{ round };

	if    ( $round eq 'prelim' ) { $self->{ round } = 'semfin'; }
	elsif ( $round eq 'semfin' ) { $self->{ round } = 'finals'; }

	$self->{ state } = 'score';
	$self->{ current } = $self->{ order }{ $self->{ round }}[ 0 ];
}

# ============================================================
sub pool_judge_ready {
# ============================================================
#** @method ( size, judge )
#   @brief Indicates that the judge is ready to start scoring accuracy
#*
	my $self    = shift;
	my $size    = shift;
	my $judge   = shift;

	my $n       = $self->{ poolsize } = $size;
	my $round   = $self->{ round };
	my $k       = $self->{ judges };
	my $athlete = $self->current_athlete();
	my $pool    = exists $athlete->{ pool }{ $round } ? $athlete->{ pool }{ $round } : ($athlete->{ pool }{ $round } = {});
	my $jid     = $judge->{ id };

	$pool->{ $jid } = { judge => $judge, status => 'ready' } unless exists $pool->{ $jid };

	my $ready  = [ grep { $pool->{ $_ }{ status } eq 'ready'  } keys %$pool ];
	my $scored = [ grep { $pool->{ $_ }{ status } eq 'scored' } keys %$pool ];
	my $p      = int( @$ready );

	return { have => $p, want => $k, all => $n, ready => $ready, scored => $scored, responded => [ @$ready, @$scored ] };
}

# ============================================================
sub record_pool_score {
# ============================================================
#** @method ( score_object )
#   @brief Records the given score within a judge's pool for online tournaments
#*
	my $self    = shift;
	my $score   = shift;

	return unless $score->{ judge }{ id };

	_normalize_presentation_score( $score );

	my $judge     = $score->{ judge };
	my $round     = $self->{ round };
	my $form      = $self->{ form };
	my $k         = $self->{ judges };
	my $n         = $self->{ poolsize };
	my $athlete   = $self->current_athlete();
	my $pool      = $athlete->{ pool }{ $round };
	my $safety    = { margin => ($n - $k)};
	my $dsq       = [ grep { $_->{ video }{ feedback } eq 'dsq' } values %$pool ];
	my $bad       = [ grep { $_->{ video }{ feedback } eq 'bad' } values %$pool ];
	my $ok        = [ grep { $_->{ video }{ feedback } eq 'ok'  } values %$pool ];
	my $valid     = [ @$ok, @$dsq ];
	my $responses = int( @$dsq ) + int( @$bad ) + int( @$ok );
	my $pending   = $timeout ? 0 : $n - $responses;
	my $dropped   = $timeout ? $n - $responses : 0;

	my $votes = {
		have => {
			dsq       => int( @$dsq ),
			ok        => int( @$ok ),
			bad       => int( @$bad ),
			valid     => int( @$valid ),
			responses => $responses,
			pending   => $pending,
			dropped   => $dropped
		},
		want => $k,
		max  => $n
	};

	$self->{ state } = 'score'; # Return to the scoring state when any judge scores
	$pool->{ $judge->{ id }} = $score;
	my $have = int( grep { $pool->{ $_ }{ status } eq 'scored' } keys %$pool);

	if( $have == $n ) {
		my $result = $self->resolve_pool();
		return $result;
	} else {
		return { status => 'in-progress', votes => $votes }
	}
}

# ============================================================
sub resolve_pool {
# ============================================================
#** @method ()
#   @brief Resolves the pool scoring in the cases: (1) all judges have
#   responded; or (2) manual intervention by the computer operator
#*
	my $self      = shift;
	my $timeout   = shift || 0;
	my $round     = $self->{ round };
	my $n         = $self->{ poolsize };
	my $k         = $self->{ judges };
	my $athlete   = $self->current_athlete();
	my $pool      = exists $athlete->{ pool }{ $round } ? $athlete->{ pool }{ $round } : ($athlete->{ pool }{ $round } = {});
	my $safety    = { margin => ($n - $k)};
	my $dsq       = [ grep { $_->{ video }{ feedback } eq 'dsq' } values %$pool ];
	my $bad       = [ grep { $_->{ video }{ feedback } eq 'bad' } values %$pool ];
	my $ok        = [ grep { $_->{ video }{ feedback } eq 'ok'  } values %$pool ];
	my $valid     = [ @$ok, @$dsq ];
	my $responses = int( @$dsq ) + int( @$bad ) + int( @$ok );
	my $pending   = $timeout ? 0 : $n - $responses;
	my $dropped   = $timeout ? $n - $responses : 0;

	my $votes = {
		have => {
			dsq       => int( @$dsq ),
			ok        => int( @$ok ),
			bad       => int( @$bad ),
			valid     => int( @$valid ),
			responses => $responses,
			pending   => $pending,
			dropped   => $dropped
		},
		want => $k,
		max  => $n
	};

	# ===== CASE 1: AT LEAST ONE DSQ VOTE HAS BEEN RAISED
	# DSQ votes are also valid scores, but raise an alarm so the Ring Captain
	# can discuss and make a decision. A DSQ decision must then be manually
	# given by the ring computer operator.
	if( $votes->{ have }{ dsq } >= 1 ) {
		return { status => 'fail', solution => 'discuss-disqualify', votes => $votes };

	# ===== CASE 2: SUFFICIENT SCORES
	} elsif( $votes->{ have }{ ok } >= $k ) {

		# ===== IF THE POOL HAS BEEN PREVIOUSLY RESOLVED, KEEP PREVIOUS RESULTS AND RETURN VOTES
		if( $athlete->{ complete }{ $round }) { return { status => 'success', votes => $votes }; }

		# ===== IF THE POOL HAS NOT BEEN PREVIOUSLY RESOLVED, RESOLVE NOW
		my @valid = shuffle (@$valid);    # Randomize
		@valid = splice( @valid, 0, $k ); # Take $k scores
		foreach my $i ( 0 .. $#valid ) {
			my $pool_score = $valid[ $i ];
			$pool_score->{ as } = $i;
			print STDERR Dumper $pool_score;
			my $score = { 
				technical => {
					mft1  => $pool_score->{ technical }{ jump }{ side },
					mft2  => $pool_score->{ technical }{ jump }{ front },
					mft3  => $pool_score->{ technical }{ jump }{ spin },
					mft4  => $pool_score->{ technical }{ consecutive },
					mft5  => $pool_score->{ technical }{ acrobatic },
					basic => $pool_score->{ technical }{ basic }
				},
				presentation => {
					creativity   => $pool_score->{ presentation }{ creativity },
					harmony      => $pool_score->{ presentation }{ harmony },
					energy       => $pool_score->{ presentation }{ energy },
					music        => $pool_score->{ presentation }{ music },
				},
				deductions => {
					stances => {
						hakdari   => $pool_score->{ deductions }{ stances }{ hakdari },
						beomseogi => $pool_score->{ deductions }{ stances }{ beomseogi },
						dwigubi   => $pool_score->{ deductions }{ stances }{ dwigubi }
					},
					minor => $pool_score->{ deductions }{ minor },
					major => $pool_score->{ deductions }{ major }
				}
			};
			$self->record_score( $i, $score );
		}
		return { status => 'success', votes => $votes };

	# ===== CASE 3: ENOUGH JUDGES DISCONNECT OR DEEM VIDEO OR NETWORK BAD TO EXHAUST SAFETY MARGIN
	} elsif( $votes->{ bad } + $votes->{ dropped } > $safety->{ margin } ) {
		my @valid  = map { $_->{ judge }{ id } } (@$valid);
		my @repeat = map { $_->{ judge }{ id } } (@$bad);

		return { status => 'fail', solution => 'replay', lockout => [ @valid ], rescore => [ @repeat ], votes => $votes };

	# ===== CASE 4: SHOULD NEVER HAPPEN
	} else {
		print STDERR "Invalid count of dropped judges.\n"; # MW
		my @valid  = map { $_->{ judge }{ id } } (@$valid);
		my @repeat = map { $_->{ judge }{ id } } (@$bad);
		print STDERR Dumper \@valid;

		return { status => 'fail', details => 'Invalid count of dropped judges', solution => 'replay', lockout => [ @valid ], rescore => [ @repeat ], votes => $votes };
	}
}

# ============================================================
sub previous_athlete {
# ============================================================
#** @method ()
#   @brief Navigates the division to the previous athlete
#*
	my $self     = shift;
	my $athletes = $self->{ athletes };
	my $i        = $self->{ current };

	$self->{ state }   = 'score';
	$self->{ current } = $i > 0 ? $i - 1 : $#$athletes;
	return $athletes->[ $self->{ current }];
}

# ============================================================
sub previous_round {
# ============================================================
	my $self  = shift;
	my $round = $self->{ round };
	my $order = $self->{ order };

	if    ( $round eq 'finals' && exists $order->{ semfin } && @{ $order->{ semfin }} > 0 ) { $self->{ round } = 'semfin'; }
	elsif ( $round eq 'semfin' && exists $order->{ prelim } && @{ $order->{ prelim }} > 0 ) { $self->{ round } = 'prelim'; }

	$self->{ state } = 'score';
	$self->{ current } = $self->{ order }{ $self->{ round }}[ 0 ];
}

# ============================================================
sub record_decision {
# ============================================================
#** @method ()
#   @brief Updates punitive decisions
#*
	my $self     = shift;
	my $decision = shift;
	my $i        = shift;
	my $athletes = $self->{ athletes };
	my $round    = $self->{ round };

	return unless $i >= 0 && $i < @$athletes;
	$athletes->[ $i ]{ decision }{ $round } = $decision;
	$athletes->[ $i ]{ complete }{ $round } = 1;
}

# ============================================================
sub record_penalty {
# ============================================================
#** @method ()
#   @brief Updates penalties
#*
	my $self     = shift;
	my $penalty  = shift;
	my $i        = shift;
	my $athletes = $self->{ athletes };
	my $round    = $self->{ round };

	return unless $i >= 0 && $i < @$athletes;
	$athletes->[ $i ]{ penalty }{ $round } = $penalty;
}

# ============================================================
sub record_score {
# ============================================================
#** @method ()
#   @brief Updates a score
#*
	my $self  = shift;
	my $judge = shift;
	my $score = shift;
	my $round = $self->{ round };

	_normalize_presentation_score( $score );
	$self->{ state } = 'score';
	my $athlete = $self->current_athlete();
	$athlete->{ scores }{ $round }[ $judge ] = $score;
}

# ============================================================
sub remove_athlete {
# ============================================================
	my $self = shift;
	my $i    = shift;
	return unless $i >= 0 && $i < @{$self->{ athletes }};
	my $athlete = splice @{$self->{ athletes }}, $i, 1;
	foreach my $list ( qw( order placement pending )) {
		next unless exists $self->{ $list };
		my $j = first_index { $_ == $i } @{ $self->{ list }};
		splice( @{ $self->{ list }}, $j, 1 );
	}
	return $athlete;
}

# ============================================================
sub update {
# ============================================================
	my $self  = shift;

	$self->calculate_scores();
	$self->calculate_placements();
	$self->calculate_round();
}

# ============================================================
sub write {
# ============================================================
	my $self  = shift;
	my $json  = new JSON::XS();
	
	$self->update();

	my $contents = $json->pretty->canonical->encode( unbless( $self->clone()));
	open FILE, ">$self->{ file }" or die "Database Write Error: Can't write to '$self->{ file }' $!";
	print FILE $contents;
	close FILE;
	chmod 0666, $self->{ file };

	return 1;
}

# ============================================================
sub _normalize_presentation_scores {
# ============================================================
	my $division = shift;
	foreach my $athlete ( @{ $division->{ athletes } || [] }) {
		foreach my $scores ( values %{ $athlete->{ scores } || {} }) {
			_normalize_presentation_score( $_ ) foreach @{ $scores || [] };
		}
		foreach my $pool ( values %{ $athlete->{ pool } || {} }) {
			_normalize_presentation_score( $_ ) foreach values %{ $pool || {} };
		}
	}
}

# ============================================================
sub _normalize_presentation_score {
# ============================================================
	my $score = shift;
	return unless ref( $score ) eq 'HASH' && ref( $score->{ presentation }) eq 'HASH';
	my $presentation = $score->{ presentation };
	return unless exists $presentation->{ choreography };

	# Older JSON divisions and clients used this field for music.
	my $legacy = delete $presentation->{ choreography };
	$presentation->{ music } = $legacy unless exists $presentation->{ music };
}

# ============================================================
sub _drop_hilo {
# ============================================================
	my $scores   = shift;
	my $category = shift;
	my $n        = shift;

	my @subtotals = map { 
		my $subcats  = $_->{ $category }; 
		my $subtotal = reduce { $a += $subcats->{ $b }; } 0.0, keys %$subcats;
		if( $category eq 'technical' ) {
			my $major    = $_->{ deductions }{ major };
			my $minor    = $_->{ deductions }{ minor };
			$subtotal   -= ($major + $minor);
		}
		$subtotal;
	} @$scores;
	my ($min, $max) = minmax @subtotals;
	my $i   = first_index { int( $_ * 10 ) == int( $min * 10 ) } @subtotals;
	my $j   = first_index { int( $_ * 10 ) == int( $max * 10 ) } @subtotals;
	my $sum = reduce { $a += $b } 0, @subtotals;
	$sum -= $min + $max;
	$sum /= $n;
	$sum = 0.0 + sprintf( "%.2f", $sum );

	return ($sum, $i, $j);
}

# ============================================================
sub _eligible_to_advance {
# ============================================================
	my ($athletes, $group, $round) = @_;
	return grep { !$decision_rank{ $athletes->[ $_ ]{ decision }{ $round } // '' } } @{ $group || [] };
}

# ============================================================
sub _sum {
# ============================================================
	my $first = shift;
	my $stack = [ $first ];
	my $sum   = 0.0;
	while( @$stack ) {
		my $node = shift @$stack;
		if( ref( $node )) { push @$stack, $node->{ $_ } foreach (keys %$node); }
		else              { $sum += $node; }
	}
	return $sum;
}

sub display          { my $self = shift; $self->{ state } = 'display'; }
sub is_display       { my $self = shift; return $self->{ state } eq 'display'; }
sub score            { my $self = shift; $self->{ state } = 'score'; }
sub list             { my $self = shift; $self->{ state } = 'list'; }

1;
