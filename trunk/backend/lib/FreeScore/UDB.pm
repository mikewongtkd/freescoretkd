package FreeScore::UDB;
use Clone qw( clone );
use Data::Structure::Util qw( unbless );
use File::Slurp qw( read_file );
use JSON::XS;
use POSIX qw( ceil );
use Tiny::Try;

# ============================================================
sub read {
# ============================================================
	my $file     = shift;
	my $contents = read_file( $file );
	my @lines    = split /\n/, $contents;
	my $json     = new JSON::XS();
	my $data     = {};
	my $round    = undef;
	my $athlete  = undef;
	my $line     = 0;
	my $order    = undef;

	while( @lines ) {
		local $_ = shift @lines;
		$line++;

		# Header, horizontal rule, or round indicator
		if( /^#/ ) {
			s/^#\s+//;
			s/\s*$//;

			# Ignore horizontal rules
			next if /^\-+/; 

			# Header
			if( /=/ ) {
				my ($key, $value) = _parse_key_value( $_ );
				$data->{ $key } = $value;

			# Round indicator
			} else {
				$round = $_;
				$order = { $round => []} unless defined $order;
			}

		# Score
		} elsif( /^\t/ ) {
			next unless $athlete;
			my @values = split /\t/, $_; shift @values;
			my $n      = int( @values );
			my $score  = pop @values;
			try { $score = $json->decode( $score ); } if( $score =~ /^[\[\{]/ );

			if( $n == 3 ) {
				my ($rcode, $fid, $jid) = @values;
				my $i = $fid; $i =~ s/^f//i; $i = int( $i ) - 1; die "Invalid Form ID '$fid' line $line in file '$file' $!" unless $i >= 0;
				my $j = $jid; $j =~ s/^[jr]/0/; $j = int( $j );  die "Invalid Judge ID '$jid' line $line in file '$file' $!" unless $j >= 0 && $j <= 7;
				$athlete->{ score }{ $rcode }{ form }[ $i ]{ judge }[ $j ] = $score;

			} elsif( $n == 2 ) {
				my ($rcode, $jid) = @values;
				my $j = $jid; $j =~ s/^[jr]/0/; $j = int( $j );  die "Invalid Judge ID '$jid' line $line in file '$file' $!" unless $j >= 0 && $j <= 7;
				$athlete->{ score }{ $rcode }{ judge }[ $j ] = $score;

			} elsif( $n == 1 ) {
				my ($jid) = @values;
				my $j = $jid; $j =~ s/^[jr]/0/; $j = int( $j );  die "Invalid Judge ID '$jid' line $line in file '$file' $!" unless $j >= 0 && $j <= 7;
				$athlete->{ score }[ $j ] = $score;

			} else {
				die "Invalid number of columns for the score identifier line $line in '$file' $!";
			}


		# Athlete
		} else {
			my @values = split /\t/;
			my $name   = shift @values;
			my $info   = {};
			while( @values ) {
				local $_ = shift @values;
				my ($key, $value) = _parse_key_value( $_ );
				$info->{ $key } = $value;
			}
			$order = [] unless defined $order;
			$athlete = {
				name => $name,
				info => $info
			};
			if( defined $round ) {
				push @{$order->{ $round }}, $athlete;
			} else {
				push @$order, $athlete;
			}
		}
	}

	my @rounds = ();
	
	if( ref( $order ) == 'HASH' ) {
		@rounds = sort &by_round_order keys %$order;
		$start  = $rounds[ 0 ];
		$data->{ round } = $start;
		my $athletes = $data->{ athletes } = [ @{$order->{ $start }}];
		$athletes->[ $_ ]{ id } = $_ foreach ( 0 .. $#$athletes );
		my $lookup = { map { $_->{ name } => $_->{ id } } @$athletes };
		$order->{ $_ } = [ map { $lookup->{ $_->{ name }} } @{ $order->{ $_ }}] foreach (@rounds);
		$data->{ order } = $order;

	} elsif( ref( $order ) == 'ARRAY' ) {
		@rounds = ();
		$data->{ order } = $order;

	} else {
		die "DATABASE ERROR: Athlete order is undefined $!";
	}
}

# ============================================================
sub write {
# ============================================================
	my $data    = shift;
	my $file    = shift;
	my $headers = shift;
	my $copy    = unbless( clone( $data ));

	foreach my $header (@$headers) {
	}
}

# ============================================================
sub _by_round_order {
# ============================================================
	my $a = shift;
	my $b = shift;
	my $arank = round_rank( $a );
	my $brank = round_rank( $b );

	return $arank <=> $brank;
}

# ============================================================
sub _parse_key_value {
# ============================================================
	local $_ = shift;
	my $json = new JSON::XS();
	my ($key, $value) = split /=/, $_, 2;
	try { $value = $json->decode( $value ); } if( $value =~ /^[\[\{]/ );

	return ($key, $value);
}

# ============================================================
sub _round_rank {
# ============================================================
	local $_ = shift;
	my $rr = { pre => 0, prelim => 0, sem => 1, semfin => 1, fin => 2, finals => 2 };

	if( exists( $rr->{ $_ })) { 
		return $rr->{ $_ }; 

	} elsif( /^ro/i ) { 
		s/^ro//; 
		return -ceil( log( int( $_ ))/log( 2 )); 

	} else { 
		die "Unknown round $_"; 
	}
}
