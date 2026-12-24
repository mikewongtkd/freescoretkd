package FreeScore::Forms::WorldClass;
use lib qw( /usr/local/freescore/lib );
use FreeScore;
use FreeScore::Forms;
use FreeScore::Forms::WorldClass::Division;
use Clone qw( clone );
use base qw( FreeScore::Forms );
use List::Util qw( all any first min max shuffle );
use List::MoreUtils qw( first_index part );
use POSIX qw( ceil );
use File::Slurp qw( read_file );
use File::Basename qw( dirname );
use File::Temp qw( tempdir );
use File::Path qw( remove_tree );
use Fcntl qw( LOCK_EX );
use JSON::XS;
use Data::Dumper;

our $SUBDIR = "forms-worldclass";

# ============================================================
sub init {
# ============================================================
	my $self       = shift;
	my $tournament = shift;
	my $ring       = shift;

	if( defined $ring ) { 
		# ===== LOAD THE DIVISIONS IN THE SPECIFIED RING
		# Note: the application may need to load both the ring and staging;
		# this is application specific, so we do not facilitate it here
		$self->{ path } = $ring eq 'staging' ? join( "/", $FreeScore::PATH, $tournament, $SUBDIR, $ring ) : sprintf( "%s/%s/%s/ring%02d", $FreeScore::PATH, $tournament, $SUBDIR, $ring ); 
		$self->{ name } = $ring;
		my $divisions = $self->load_ring( $ring );
		$self->{ divisions } = [];
		foreach my $id (@$divisions) {
			my $file = sprintf( "%s/div.%s.txt", $self->{ path }, $id );
			next unless -e $file;
			my $division = new FreeScore::Forms::WorldClass::Division( $self->{ path }, $id );
			$division->{ ring } = $ring eq 'staging' ? $ring : int( $ring );
			push @{ $self->{ divisions }}, $division;
		}
		$self->_select_active_division();
		$self->read_draws();

	} else { 
		# ==== LOAD THE DIVISIONS IN STAGING
		$self->{ path } = sprintf( "%s/%s/%s", $FreeScore::PATH, $tournament, $SUBDIR ); 
		my ($divisions, $rings) = $self->load_all();
		my $loaded = [];
		foreach my $id (@$divisions) {
			my $division = new FreeScore::Forms::WorldClass::Division( "$self->{ path }/staging", $id );
			$division->{ ring } = 'staging';
			push @$loaded, $division;
		}

		# ===== LOAD THE DIVISIONS IN EACH RING
		foreach my $ring (@$rings) {
			$self->{ path } = sprintf( "%s/%s/%s/ring%02d", $FreeScore::PATH, $tournament, $SUBDIR, $ring ); 
			my $ring_divisions = $self->load_ring( $ring );
			foreach my $id (@$ring_divisions) {
				my $division = new FreeScore::Forms::WorldClass::Division( $self->{ path }, $id );
				$division->{ ring } = int( $ring );
				push @$loaded, $division;
			}
		}
		$self->{ divisions } = $loaded;

		# ===== RESTORE THE CURRENT PATH
		$self->{ path } = sprintf( "%s/%s/%s", $FreeScore::PATH, $tournament, $SUBDIR ); 
		$self->read_draws();
	}
}

# ============================================================
sub create_division {
# ============================================================
	my $self     = shift;
	my $divid    = shift;
	my $division = new FreeScore::Forms::WorldClass::Division( $self->{ path }, $divid );

	return $division;
}

# ============================================================
sub delete_division {
# ============================================================
	my $self     = shift;
	my $divid    = shift;
	my $i        = first_index { $_->{ name } eq $divid } @{ $self->{ divisions }};

	return unless $i >= 0;

	# Advance to next division if deleting the current division
	if( $divid eq $self->{ current } ) { $self->next(); }

	# Delete the division file
	my $division = splice @{ $self->{ divisions }}, $i, 1;
	unlink $division->{ file } if -e $division->{ file };

	# Delete the division history
	my $history = $division->{ file } . ",v";
	unlink $history if -e $history;
}

# ============================================================
sub delete_draws {
# ============================================================
	my $self  = shift;
	my $file  = undef;
	if( $self->{ path } =~ /\b(?:staging|ring\d+)/i ) {
		$file = $self->{ path };
		$file =~ s/(?:staging|ring\d+)\/?/draws.json/i;
	} else {
		$file = "$self->{ path }/draws.json";
	}
	$self->{ draws } = undef;
	unlink $file;
}

# ============================================================
sub get_only {
# ============================================================
	my $self     = shift;
	my $judge    = shift;
	my $i        = $self->{ current };
	my $division = $self->{ divisions }[ $i ];
	$self->{ divisions } = [ $division ];
	return $division->get_only( $judge );
}

# ============================================================
sub merge_flights {
# ============================================================
	my ($self, $divid, $destination, $automatic) = @_;
	$destination //= $self->{ name };
	die "Invalid semifinal destination\n" unless $destination eq 'staging' || $destination =~ /\A[0-9]+\z/;
	$destination = int( $destination ) if $destination ne 'staging';
	my $root = dirname( $self->{ path } );
	my $target = $destination eq 'staging' ? 'staging' : sprintf( 'ring%02d', $destination );
	die "Destination $target does not exist\n" unless -d "$root/$target";

	my ($base) = $divid =~ /\A([\w.]+)[a-z]\z/i;
	die "Invalid flight name $divid\n" unless defined $base;

	my ($lock, @locations) = $automatic ? @$automatic : _lock_merge( $root, $base );
	my $load = sub {
		my ($id) = @_;
		my @found = grep { -f "$root/$_/div.$id.txt" } @locations;
		return if $automatic && !@found;
		die "Flight $id not found\n" unless @found;
		die "Flight $id occurs in multiple locations: @found\n" if @found > 1;
		my $location = $found[0];
		my $flight = FreeScore::Forms::WorldClass::Division->new( "$root/$location", $id );
		$flight->{ ring } = $location eq 'staging' ? 'staging' : int( substr( $location, 4 ));
		return $flight;
	};
	my $selected = $load->( $divid );
	die "$divid is not a flight\n" unless $selected->is_flight();
	my @group = @{ $selected->{ flight }{ group } };
	my %expected;
	for my $id (@group) {
		die "Invalid or duplicate flight $id in $base\n" unless $id =~ /\A\Q$base\E[a-z]\z/i && !$expected{$id}++;
	}
	die "Invalid flight group for $divid\n" unless @group >= 2 && $expected{$divid};

	my (@flights, @advance);
	my %rings = ( $destination => 1 );
	for my $location (@locations) {
		return if $automatic && -e "$root/$location/div.$base.txt";
		die "Division $base already exists in $location\n" if -e "$root/$location/div.$base.txt";
	}
	for my $id (@group) {
		my $flight = $id eq $divid ? $selected : $load->( $id );
		return if $automatic && !$flight;
		my $meta = $flight->{ flight };
		die "Flight $id has inconsistent group information\n" unless $meta
			&& $meta->{ id } eq substr( $id, -1 )
			&& join( ',', sort @{ $meta->{ group } } ) eq join( ',', sort @group );
		return if $automatic && $meta->{ state } ne 'complete';
		die "Flight $id is not complete\n" unless $meta->{ state } eq 'complete';
		$rings{ $flight->{ ring } } = 1;
		push @flights, $flight;
	}

	my %advancing;
	for my $flight (@flights) {
		my $count = ($selected->{ method } // '') eq 'aau-single-cutoff' ? 4 : ceil( @{ $flight->{ athletes } } / 2 );
		my $placement = $flight->{ placement }{ prelim } || [];
		die "Flight $flight->{ name } has insufficient placements\n" if @$placement < $count;
		for my $index (@$placement[0 .. $count - 1]) {
			die "Invalid placement in flight $flight->{ name }\n" unless defined $index && $index =~ /^\d+$/;
			my $athlete = $flight->{ athletes }[$index] or die "Invalid placement in flight $flight->{ name }\n";
			die "Duplicate advancing athlete $athlete->{ name }\n" if $advancing{ $athlete->{ name } }++;
			my $copy = clone( $athlete );
			delete $copy->{ scores }{ prelim };
			push @advance, $copy;
		}
		$flight->{ flight }{ state } = 'merged';
	}

	my $merged = $selected->clone();
	$merged->{ name } = $base;
	$merged->{ path } = "$root/$target";
	$merged->{ file } = "$merged->{ path }/div.$base.txt";
	$merged->{ ring } = $destination;
	$merged->{ round } = 'semfin';
	$merged->{ current } = 0;
	$merged->{ form } = 0;
	$merged->{ state } = 'score';
	$merged->{ order } = { semfin => [0 .. $#advance] };
	delete $merged->{ $_ } foreach qw( flight placement pending );
	delete $merged->{ forms }{ prelim };
	$merged->{ athletes } = [ shuffle @advance ];
	$merged->{ athletes }[$_]{ id } = $_ for 0 .. $#advance;
	$merged->normalize();
	_publish_merge( $root, $merged, 0, @flights );

	my %updated = map { $_->{ name } => $_ } @flights;
	for my $item (@{ $self->{ divisions } }) {
		$item = $updated{ $item->{ name } } if exists $updated{ $item->{ name } };
	}
	push @{ $self->{ divisions } }, $merged if $destination eq $self->{ name } || $destination eq 'staging';
	$self->_select_active_division();
	return wantarray ? ($merged, \%rings) : $merged;
}

# ============================================================
sub merge_groups {
# ============================================================
	my ($self, $base, $automatic) = @_;
	die "Invalid division name\n" unless defined $base && $base =~ /\A[\w.]+\z/;
	my $root = dirname( $self->{ path } );
	my ($lock, @locations) = $automatic ? @$automatic : _lock_merge( $root, $base );
	my (%groups, $stage);
	for my $location (@locations) {
		my $path = "$root/$location";
		opendir my $dir, $path or die "Cannot read $path: $!\n";
		my @ids = map { /\Adiv\.(\Q$base\E[a-z]?)\.txt\z/i ? $1 : () } readdir $dir;
		closedir $dir;
		for my $id (@ids) {
			my $division = FreeScore::Forms::WorldClass::Division->new( $path, $id );
			$division->{ ring } = $location eq 'staging' ? 'staging' : int( substr( $location, 4 ));
			if( lc($id) eq lc($base) ) {
				die "Duplicate top player division $base\n" if $stage;
				$stage = $division;
			} elsif( $division->is_group() && !$division->is_flight() ) {
				my $letter = uc substr( $id, -1 );
				die "Duplicate group $id\n" if $groups{$letter};
				$groups{$letter} = $division;
			}
		}
	}

	my @letters = sort keys %groups;
	return if $automatic && @letters < 2;
	die "At least two groups are required for $base\n" unless @letters >= 2;
	my (%winners, %names);
	for my $i (0 .. $#letters) {
		my $letter = $letters[$i];
		return if $automatic && $letter ne chr( ord('A') + $i );
		die "Missing Group " . chr( ord('A') + $i ) . " for $base\n" unless $letter eq chr( ord('A') + $i );
		my $group = $groups{$letter};
		unless( $group->round_complete( 'ro2' )) {
			return if $automatic;
			die "Group $group->{ name } is not complete\n";
		}
		my $matches = $group->method( 'ro2' )->matches();
		die "Group $group->{ name } has no final match\n" unless $matches;
		my $winner = $matches->first()->winner();
		die "Group $group->{ name } has no winner\n" unless defined $winner && $group->{ athletes }[$winner];
		my $athlete = $group->{ athletes }[$winner];
		die "Duplicate winner $athlete->{ name } in $base\n" if $names{ $athlete->{ name } }++;
		$winners{$letter} = { name => $athlete->{ name }, info => clone( $athlete->{ info } || {} ) };
	}

	my $existing = defined $stage;
	if( $existing ) {
		my %slots;
		for my $athlete (@{ $stage->{ athletes } }) {
			my ($letter) = $athlete->{ name } =~ /\AWinner of Group ([a-z])\z/i;
			return if $automatic && !defined $letter;
			die "Division $base already has contestants or an invalid placeholder\n" unless defined $letter;
			$letter = uc $letter;
			return if $automatic && !$winners{$letter};
			die "Unexpected or duplicate placeholder for Group $letter in $base\n" if !$winners{$letter} || $slots{$letter}++;
			die "Division $base already has scores\n" if any { defined $_ && $_->started() } values %{ $athlete->{ scores } || {} };
			@$athlete{qw( name info )} = @{ $winners{$letter} }{qw( name info )};
		}
		die "Missing group placeholders in $base\n" unless keys %slots == @letters;
	} else {
		my $template = $groups{A};
		my $size = 2 ** ceil( log( scalar @letters ) / log( 2 ));
		my $description = $template->{ description };
		$description =~ s/\s*[-–—,:]?\s*\bgroup\s+[a-z]\s*\z//i;
		my %forms;
		for( my $n = $size; $n >= 2; $n /= 2 ) {
			my $code = "ro$n";
			my $forms = $template->{ forms }{$code} || [ $template->{ forms }{ ro2 }[0] ];
			$forms{$code} = clone( $forms );
		}
		$stage = FreeScore::Forms::WorldClass::Division->from_json({
			name => $base, description => $description, method => $template->{ method },
			judges => $template->{ judges }, forms => \%forms, round => "ro$size",
			state => 'score', current => 0, form => 0, ring => $self->{ name },
			path => $self->{ path }, file => "$self->{ path }/div.$base.txt",
			athletes => [ map { $winners{$_} } @letters ],
			order => { "ro$size" => [0 .. $#letters] }
		});
		$stage->{ athletes }[$_]{ id } = $_ for 0 .. $#letters;
		$stage->normalize();
	}
	_publish_merge( $root, $stage, $existing );
	my $index = first_index { $_->{ name } eq $stage->{ name } } @{ $self->{ divisions } };
	if( $index >= 0 ) { $self->{ divisions }[$index] = $stage; }
	elsif( $stage->{ ring } eq $self->{ name } ) { push @{ $self->{ divisions } }, $stage; }
	return wantarray ? ($stage, { $stage->{ ring } => 1 }) : $stage;
}

# ============================================================
sub next_available {
# ============================================================
	my $self      = shift;
	my $requested = shift || undef;
	my $divisions = {};
	my $path      = $self->{ path };
	$path =~ s/\/?ring\d+\/?// if( $path =~ /ring\d+/ );

	# Read all divisions in the database
	my @div_ids = map { s/$path\/(?:ring\d+|staging)\/div\.//; s/\.txt//; $_; } split /\n/, `ls $path/ring*/div*.txt $path/staging/div*.txt 2>/dev/null`;

	foreach my $id (@div_ids) {
		my ($type, $number, $letter) = $id =~ /^([A-Za-z]+)(\d+)(\w+)?$/;
		$number = int( $number );
		$divisions->{ $type }{ $number } = 1;
	}

	foreach my $type (sort keys %$divisions) {
		my @numbers   = keys %{ $divisions->{ $type }};
		my $min       = min @numbers;
		my $max       = max @numbers;
		my @available = ();

		for my $i ( $min .. ($max + 1)) {
			next if exists $divisions->{ $type }{ $i };
			push @available, $i;
		}

		$divisions->{ $type } = [ sort { $a <=> $b } @available ];
	}

	if( defined $requested && exists $divisions->{ $requested } ) {
		return sprintf( "%s%02d", $requested, (shift @{ $divisions->{ $requested }}));

	} else {
		# Find the type with the largest available division number
		my ($largest) = sort { 
			$divisions->{ $b }[ -1 ] <=> $divisions->{ $a }[ -1 ];
		} keys %$divisions;
		return sprintf( "%s%02d", $largest, (shift @{ $divisions->{ $largest }}));
	}
}

# ============================================================
sub read_draws {
# ============================================================
	my $self  = shift;
	my $file  = undef;

	if( $self->{ path } =~ /\b(?:staging|ring\d+)/i ) {
		$file = $self->{ path };
		$file =~ s/(?:staging|ring\d+)\/?/draws.json/i;
	} else {
		$file = "$self->{ path }/draws.json";
	}
	return undef unless( -e $file );

	my $data  = read_file( $file );
	my $json  = new JSON::XS();
	my $draws = $json->decode( $data );

	# Prune leafless branches
	foreach my $event (keys %$draws) {
		next if( $event eq 'settings' );
		my $genders = $draws->{ $event };
		foreach my $gender (keys %$genders) {
			my $ages = $genders->{ $gender };
			foreach my $age (keys %$ages) {
				my $rounds = $ages->{ $age };
				foreach my $round (keys %$rounds) {
					my $forms = $rounds->{ $round };
					delete $draws->{ $event }{ $gender }{ $age }{ $round } unless @$forms;
				}
				delete $draws->{ $event }{ $gender }{ $age } unless keys %$rounds;
			}
			delete $draws->{ $event }{ $gender } unless keys %$ages;
		}
		delete $draws->{ $event } unless keys %$genders;
	}

	$self->{ draws } = $draws;
	return $draws;
}

# ============================================================
sub split_division {
# ============================================================
	my $self     = shift;
	my $divid    = shift;
	my $flights  = shift;
	my $i        = first_index { $_->{ name } eq $divid } @{ $self->{ divisions }};

	return unless $i >= 0;
	my $division = $self->{ divisions }[ $i ];
	my @flights  = $division->split( $flights );

	$self->delete_division( $divid );
}

# ============================================================
sub update_division {
# ============================================================
	my $self     = shift;
	my $division = shift;

	my $i = first_index { $_->{ name } eq $division->{ name } } @{ $self->{ divisions }};
	# New division
	if( $i < 0 ) { 
		push @{ $self->{ divisions }}, $division; 

	# Merge with existing division
	} else { 
		my $previous = $self->{ divisions }[ $i ];
		my $score    = {};
		foreach my $athlete (@{ $previous->{ athletes }}) { $score->{ $athlete->{ name }} = $athlete; }
		foreach my $i (0 .. $#{ $division->{ athletes }}) {
			my $name = $division->{ athletes }[ $i ]{ name };
			$division->{ athletes }[ $i ] = $score->{ $name } if( exists $score->{ $name } );
			$division->{ athletes }[ $i ]{ id } = $i;
		}
		$self->{ divisions }[ $i ] = $division; 
	}
}

# ============================================================
sub write_draws {
# ============================================================
	my $self  = shift;
	my $draws = shift;
	my $file  = undef;
	if( $self->{ path } =~ /\b(?:staging|ring\d+)/i ) {
		$file = $self->{ path };
		$file =~ s/(?:staging|ring\d+)\/?/draws.json/i;
	} else {
		$file = "$self->{ path }/draws.json";
	}

	# Filter out blanks
	my $count = { event => 0, gender => 0, age => 0 };
	foreach my $ev (keys %$draws) {
		next if( $ev eq 'settings' );
		$count->{ event } = 0;
		foreach my $gender (keys %{$draws->{ $ev }}) {
			$count->{ gender } = 0;
			foreach my $age (keys %{$draws->{ $ev }{ $gender }}) {
				$count->{ age } = 0;
				foreach my $round (keys %{$draws->{ $ev }{ $gender }{ $age }}) {
					my @forms = grep { $_ ne '' } @{$draws->{ $ev }{ $gender }{ $age }{ $round }};
					my $n     = int( @forms );
					if( $n > 0 ) {
						$draws->{ $ev }{ $gender }{ $age }{ $round } = [ @forms ];
						$count->{ $_ } += $n foreach( qw( event gender age ));
					} else {
						delete $draws->{ $ev }{ $gender }{ $age }{ $round };
					}
				}
				delete $draws->{ $ev }{ $gender }{ $age } unless $count->{ age } > 0;
			}
			delete $draws->{ $ev }{ $gender } unless $count->{ gender } > 0;
		}
		delete $draws->{ $ev } unless $count->{ event } > 0;
	}

	my $json  = new JSON::XS();
	open FILE, ">$file" or die "Database Error: Can't write draws to '$file' $!";
	print FILE $json->canonical->pretty->encode( $draws );
	close FILE;
}

# ============================================================
sub prepare_automatic_merge {
# ============================================================
	my ($class, $division) = @_;
	my $id = $division->{ name };
	my ($base) = $id =~ /\A([\w.]+)[a-z]\z/i;
	return unless defined $base;
	my ($path, $location) = $division->{ file } =~ m{\A((?:.*/)?(staging|ring[0-9]+))/div\.\Q$id\E\.txt\z};
	return unless defined $location;
	my $ring = $location eq 'staging' ? $location : int( substr( $location, 4 ));
	my $progress = bless { path => $path, name => $ring, divisions => [ $division ] }, $class;

	# Hold the same lock across the source write and the cross-ring scan.
	my $locked = [ _lock_merge( dirname( $path ), $base ) ];
	if( $division->is_flight() && -f $division->{ file } ) {
		# A different ring may have merged this flight since it was loaded.
		open my $fh, '<', $division->{ file } or die "Cannot read $division->{ file }: $!\n";
		while( my $line = <$fh> ) {
			last unless $line =~ /^#/;
			next unless $line =~ /^# flight=/;
			$division->{ flight }{ state } = 'merged' if $line =~ /;state:merged\s*$/;
			last;
		}
	}
	return sub {
		if( $division->is_flight() ) {
			return unless $division->{ flight }{ state } eq 'complete';
			my $merged = $progress->merge_flights( $id, $ring, $locked );
			$division->{ flight }{ state } = 'merged' if $merged;
		} elsif( $division->round_complete( 'ro2' ) ) {
			$progress->merge_groups( $base, $locked );
		}
	};
}

# ============================================================
sub _lock_merge {
# ============================================================
	my ($root, $base) = @_;
	# All callers for the same division lock the same file, regardless of ring.
	open my $lock, '>>', "$root/.merge-$base.lock" or die "Cannot open merge lock: $!\n";
	flock( $lock, LOCK_EX ) or die "Cannot lock $base: $!\n";

	opendir my $dir, $root or die "Cannot read $root: $!\n";
	my @locations = grep { /\A(?:staging|ring[0-9]+)\z/ && -d "$root/$_" } readdir $dir;
	closedir $dir;
	return ($lock, @locations);
}

# ============================================================
sub _publish_merge {
# ============================================================
# Prepare every file before replacing any flight. Keep the original inodes
# until the new semifinal has been published without overwriting a file.
# ------------------------------------------------------------
	my ($root, $merged, $replace, @flights) = @_;
	my $work = tempdir( '.merge-XXXXXXXX', DIR => $root, CLEANUP => 0 );
	my @replaced;
	my $ok = eval {
		for my $division (@flights, $merged) {
			local $division->{ file } = "$work/$division->{ name }.new";
			$division->write( skip_merge => 1 );
		}
		for my $flight (@flights) {
			my $name = $flight->{ name };
			link( $flight->{ file }, "$work/$name.old" ) or die "Cannot back up $name: $!\n";
			rename( "$work/$name.new", $flight->{ file } ) or die "Cannot update $name: $!\n";
			push @replaced, $flight;
		}
		my $new = "$work/$merged->{ name }.new";
		if( $replace ) {
			rename( $new, $merged->{ file } ) or die "Cannot update top player stage: $!\n";
		} else {
			my $label = @flights ? "semifinal" : "top player division";
			link( $new, $merged->{ file } ) or die "Cannot publish $label: $!\n";
		}
		1;
	};
	my $error = $@;
	if( !$ok ) {
		my @failed;
		for my $flight (reverse @replaced) {
			rename( "$work/$flight->{ name }.old", $flight->{ file } ) or push @failed, $flight->{ name };
		}
		die "$error Restoring @failed failed. Backups are in $work\n" if @failed;
	}
	remove_tree( $work );
	die $error unless $ok;
}

# ============================================================
sub _select_active_division {
# ============================================================
	my $self = shift;
	my $current = $self->current();
	return unless $current && $current->is_flight() && $current->{ flight }{ state } eq 'merged';
	my $base = $current->{ name };
	my $suffix = $current->{ flight }{ id };
	$base =~ s/\Q$suffix\E\z//;
	my @available = grep { !$_->is_flight() || $_->{ flight }{ state } ne 'merged' } @{ $self->{ divisions } };
	my $next = (first { $_->{ name } eq $base } @available) || $available[0];
	$self->{ current } = $next ? $next->{ name } : undef;
}

1;
