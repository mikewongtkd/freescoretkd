package FreeScore::Client::Ping;
use lib qw( /usr/local/freescore/lib );
use base qw( Clone );
use List::Util qw( sum );
use Scalar::Util qw( weaken );
use Time::HiRes qw( clock_gettime CLOCK_MONOTONIC );
use Date::Manip::Date ();
use Mojo::IOLoop;
use Try::Tiny;

use constant PONG_WINDOW => 25;

# ============================================================
sub new {
# ============================================================
	my ($class) = map { ref || $_ } shift;
	my $self = bless {}, $class;
	$self->init( @_ );
	return $self;
}

# ============================================================
sub init {
# ============================================================
	my $self   = shift;
	my $client = shift;

	$self->{ sent }        = {};
	$self->{ client }      = $client;
	weaken( $self->{ client } );
	$client->{ timedelta } = 0;
	$self->{ timestats }   = [];
	$self->{ speed } = { normal => 30, fast => 15, faster => 5, fastest => 1 };
}

# ============================================================
sub changed {
# ============================================================
	my $self = shift;
	return 0 unless exists $self->{ health };
	my $health = $self->health();

	return $self->{ health } eq $health;
}

# ============================================================
sub count {
# ============================================================
	my $self = shift;
	return int( keys %{ $self->{ sent }});
}

# ============================================================
sub fast {
# ============================================================
	my $self = shift;
	$self->go( $self->{ speed }{ fast });
}

# ============================================================
sub faster {
# ============================================================
	my $self = shift;
	$self->go( $self->{ speed }{ faster });
}

# ============================================================
sub fastest {
# ============================================================
	my $self = shift;
	$self->go( $self->{ speed }{ fastest });
}

# ============================================================
sub go {
# ============================================================
	my $self     = shift;
	my $interval = shift;
	return if $self->{ interval } == $interval;

	$self->stop();
	$self->start( $interval );
}

# ============================================================
sub health {
# ============================================================
	my $self = shift;
	my $dropped = $self->count();

	return 'strong' if( $dropped <= 1  );
	return 'good'   if( $dropped <= 5  );
	return 'weak'   if( $dropped <= 10 );
	return 'bad'    if( $dropped <= 20 );
	return 'dead'   if( $dropped >  20 );
}

# ============================================================
sub last {
# ============================================================
	my $self = shift;
	my @keys = sort keys %{$self->{ sent }};
	return shift @keys;
}

# ============================================================
sub normal {
# ============================================================
	my $self = shift;
	$self->go( $self->{ speed }{ normal });
}

# ============================================================
sub pong {
# ============================================================
	my $self      = shift;
	my $server_ts = shift;
	my $client_ts = shift;
	my $client    = $self->{ client };
	return unless $client;

	my $sent = delete $self->{ sent }{ $server_ts };
	if( defined $sent ) {
		$self->{ latency_ms } = int( 1000 * (clock_gettime( CLOCK_MONOTONIC ) - $sent) + 0.5 );
	}

	try {
		my $date1     = Date::Manip::Date->new( $server_ts );
		my $date2     = Date::Manip::Date->new( $client_ts );
		my $delta     = $date1->calc( $date2 );

		my $samples = $self->{ timestats };
		push @$samples, _total_seconds( $delta );
		shift @$samples if @$samples > PONG_WINDOW;
		$client->{ timedelta } = sum( @$samples ) / @$samples;
	} catch {

		print STDERR "One or more invalid dates ($server_ts, $client_ts) $_";
	};

	my $health = $self->health();

	if(    $health eq 'strong' ) { $self->normal();  }
	elsif( $health eq 'good'   ) { $self->fast();    }
	elsif( $health eq 'weak'   ) { $self->faster();  }
	elsif( $health eq 'bad '   ) { $self->fastest(); }
	elsif( $health eq 'dead'   ) { $self->stop();    }

	my $changed = $health eq $self->{ health } ? 0 : 1;
	$self->{ health } = $health;

	return $changed;
}

# ============================================================
sub quit {
# ============================================================
# Stop pinging client and close the websocket connection from the server-side
# ------------------------------------------------------------
	my $self   = shift;
	$self->stop();

	my $client = $self->{ client } or return;
	my $ws = $client->{ websocket };
	return unless defined $ws;
	$ws->finish();
}

# ============================================================
sub start {
# ============================================================
	my $self     = shift;
	my $interval = shift || $self->{ speed }{ normal };
	return unless $self->{ client };
	$self->stop();

	$self->{ interval } = $interval;

	$self->{ id } = Mojo::IOLoop->recurring( $interval => sub ( $ioloop ) {
		my $client = $self->{ client } or return $self->stop();
		my $ws = $client->{ websocket } or return $self->stop();
		my $now = Date::Manip::Date->new( 'now GMT' )->printf( '%O' ) . 'Z';
		$self->{ sent }{ $now } = clock_gettime( CLOCK_MONOTONIC );

		if( $self->count() >= 25 ) {
			my $last = $self->last();
			delete $self->{ sent }{ $last };
		}

		my $ping = { type => 'server', action => 'ping', ring => $client->ring(), cid => $client->cid(), gid => $client->gid(), role => $client->role(), server => { timestamp => $now }};
		$ws->send({ json => $ping });
	});
}

# ============================================================
sub stop {
# ============================================================
# Stop pinging client (do not close the websocket)
# ------------------------------------------------------------
	my $self = shift;
	my $id   = $self->{ id };

	return unless $id;

	Mojo::IOLoop->remove( $id );
	delete $self->{ id };
}

# ============================================================
sub _total_seconds {
# ============================================================
	my $delta = shift;
	my $weight = { h => 3600, m => 60, s => 1 };
	return sum map { int( $delta->printf( "\%$_\v" )) * $weight->{ $_ } } qw( h m s );
}

1;
