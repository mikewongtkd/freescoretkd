<?php 
	$clear_cookie = time() - 3600; # set cookie expiration data to an hour ago (expire immediately)
	include( "../../include/php/config.php" ); 
	setcookie( 'judge', '', $clear_cookie, '/' );
	setcookie( 'role', 'display', 0, '/' );
	$i = isset( $_GET[ 'ring' ] ) ? $_GET[ 'ring' ] : $_COOKIE[ 'ring' ];
	$k = json_decode( $tournament )->rings->count;
	if( $i == 'staging' || (ctype_digit( $i ) && (integer) $i >= 1 && (integer) $i <= $k)) { 
		setcookie( 'ring', $i, 0, '/' ); 
		$cookie_set = true;
	} else {
		setcookie( 'ring', 1, 0, '/' ); 
	}
?>
<html>
	<head>
		<meta name="viewport" content="width=device-width, initial-scale=1" />
		<link href="../../include/bootstrap/css/bootstrap.min.css" rel="stylesheet" />
		<link href="../../include/bootstrap/css/freescore-theme.min.css" rel="stylesheet" />
		<link href="../../include/css/forms/freestyle/display.css" rel="stylesheet" />
		<link href="../../include/alertify/css/alertify.min.css" rel="stylesheet" />
		<link href="../../include/alertify/css/themes/default.min.css" rel="stylesheet" />
		<script src="../../include/jquery/js/jquery.js"></script>
		<script src="../../include/jquery/js/screenfull.min.js"></script>
		<script src="../../include/alertify/alertify.min.js"></script>
		<script src="../../include/jquery/js/jquery-ui.min.js"></script>
		<script src="../../include/jquery/js/jquery.howler.min.js"></script>
		<script src="../../include/jquery/js/jquery.purl.js"></script>
		<script src="../../include/jquery/js/jquery.cookie.js"></script>
		<script src="../../include/jquery/js/jquery.totemticker.min.js"></script>
		<script src="../../include/bootstrap/js/bootstrap.min.js"></script>
		<script src="../../include/bootstrap/add-ons/bootbox.min.js"></script>
		<script src="../../include/js/freescore.js"></script>
		<script src="../../include/js/forms/freestyle/athlete.class.js"></script>
		<script src="../../include/js/forms/freestyle/division.class.js"></script>
	</head>
	<body class="freestyle-display">
		<div id="display">
			<div id="scoreboard">
				<div class="judges">
					<div class="judge" id="referee"></div>
					<div class="judge" id="j1"></div>
					<div class="judge" id="j2"></div>
					<div class="judge" id="j3"></div>
					<div class="judge" id="j4"></div>
					<div class="judge" id="j5"></div>
					<div class="judge" id="j6"></div>
				</div>
				<div class="athlete">
					<div class="flag"></div><div class="name"></div>
					<div class="deductions">
					</div>
					<div class="score"></div>
				</div>
				<div class="division"></div>
			</div>
			<div id="leaderboard">
				<table id="leaderboard-table">
				</table>
			</div>
			<div id="order-list">
				<table id="order-table">
				</table>
			</div>
		</div>
		<script>
			var host       = '<?= $host ?>';
			var tournament = <?= $tournament ?>;
			var ring       = { num: <?= $i ?> };
			var judges     = { name : [ 'referee', 'j1', 'j2', 'j3', 'j4', 'j5', 'j6' ] };
			var html       = FreeScore.html;
			var ws         = new WebSocket( `<?= $config->websocket( 'freestyle', $i ) ?>` );
			const display = document.getElementById( 'display' );
			const view = { x: 0, y: 0, zoom: 1 };
			const fitDisplay = () => {
				const fit = Math.min( window.innerWidth / display.offsetWidth, window.innerHeight / display.offsetHeight );
				display.style.transform = `translate(-50%, -50%) scale(${fit * view.zoom}) translate(${view.x}%, ${view.y}%)`;
			};

			window.addEventListener( 'resize', fitDisplay );
			fitDisplay();

			const adjustments = {
				'=': { zoom: 5 },
				'-': { zoom: -5 },
				ArrowUp: { y: -5 },
				ArrowDown: { y: 5 },
				ArrowLeft: { x: -5 },
				ArrowRight: { x: 5 }
			};
			window.addEventListener( 'keydown', ev => {
				if( ev.ctrlKey || ev.metaKey || ev.altKey || !Object.prototype.hasOwnProperty.call( adjustments, ev.key )) { return; }
				ev.preventDefault();
				const { x = 0, y = 0, zoom = 0 } = adjustments[ ev.key ];
				view.x += x;
				view.y += y;
				view.zoom = Math.max( 5, Math.round( view.zoom * 100 ) + zoom ) / 100;
				fitDisplay();
				alertify.dismissAll();
				alertify.notify( zoom ? `Zoom: ${Math.round( view.zoom * 100 )}%` : `Pan: X: ${view.x}%, Y: ${view.y}%` );
			});
			alertify.notify( "Arrow keys to pan, '=' or '-' to zoom. Click to toggle fullscreen." );
			$( 'body' ).click( () => {
				if( screenfull.enabled ) { screenfull.toggle(); }
			});

			ws.onopen = function() {
				var request  = { data : { type : 'division', action : 'read' }};
				request.json = JSON.stringify( request.data );
				ws.send( request.json );
			};

			ws.onmessage = function( response ) {
				var update = JSON.parse( response.data );
				console.log( update );

				if( ! defined( update.division )) { return; }
				var division = new Division( update.division );
				if     ( division.state.is.score() ) { refresh.scoreboard( division ); }
				else if( division.state.is.list()  ) { refresh.list( division ); }
				else                                 { refresh.leaderboard( division ); }
			}

			var sum = ( obj ) => { return parseFloat( Object.keys( obj ).reduce(( acc, cur ) => { acc += Number( obj[ cur ] ); return acc; }, 0.0)).toFixed( 1 ); };

			var refresh = { 
				scoreboard: function( division ) {
					$( '#scoreboard' ).show();
					$( '#leaderboard' ).hide();
					$( '#order-list' ).hide();
					var athlete = division.current.athlete();
					var round   = division.current.roundId();
					refresh.athlete( athlete );

					judges.num   = division.judges();
					refresh.judges( division );

					$( '#scoreboard .division' ).html( division.description() );

					const decision = athlete.score.decision( round );
					if( decision ) { $( '.score' ).addClass( 'score-decision' ).text( decision ); }
					else if( athlete.score.complete( round ) ) { refresh.total( athlete, round ); }
				},
				athlete: function( athlete ) {
					$( '.athlete .name' ).html( athlete.display.name() );
					const flag = athlete.flag();
					$( '.athlete .flag' ).empty();
					if( flag ) { $( '.athlete .flag' ).append( html.img.clone().attr({ src: '../../images/flags/' + flag })); }
					$( '.score' ).removeClass( 'score-decision' ).empty();
					$( '.judge' ).empty();
				},
				judges: function( division ) {
					var athlete = division.current.athlete();

					// ===== DISABLE UNUSED JUDGE POSITIONS
					$( '.judge' ).removeClass( 'judge-disabled' );
					for( var i = judges.num; i < 7; i++ ) { $( '#' + judges.name[ i ] ).addClass( 'judge-disabled' ); }

					var round    = division.current.roundId();
					var complete = athlete.score.complete( round );
					var scores   = athlete.scores( round );
					var adjusted = athlete.adjusted( round );
					if( athlete.score.decision( round ) || !scores ) { return; }
					var drop     = { min: defined( adjusted.min ), max: defined( adjusted.max )};

					// Drop the high and low score if there are more than 3
					// judges, and the high and low scores are identified
					drop.hilo    = judges.num > 3 && drop.min && drop.max;

					// ===== REFRESH EACH JUDGE
					if( complete ) { 
						scores.forEach( refresh.judge.score );
						[ 'technical', 'presentation' ].forEach(( category, i ) => {
							if( ! drop.hilo ) { return; }
							[ 'min', 'max' ].forEach(( minmax, i ) => {
								var j   = adjusted[ minmax ][ category ];
								var div = $( '#' + judges.name[ j ] + ' .' + category );
								div.addClass( 'ignore' );
							});
						});

					} else {
						scores.forEach( (score, i) => {
							if( athlete.score.judgeComplete( round, i ) ) { refresh.judge.submitted( score, i ); }
						});
					}
				},
				judge: {
					// ===== SHOW THE JUDGE'S SCORE
					score: ( score, i ) => {
						if( ! defined( score )) { score = { technical: [], presentation: [], deductions: [] }; }
						var div          = $( '#' + judges.name[ i ] );
						var deductions   = score.deductions.minor + score.deductions.major;
						var technical    = html.div.clone().addClass( 'technical' )    .html( (parseFloat( sum( score.technical )) - deductions).toFixed( 1 ));
						var presentation = html.div.clone().addClass( 'presentation' ) .html( (parseFloat( sum( score.presentation ))).toFixed( 1 ));
						div.empty().append( technical, presentation );
					},
					// ===== SHOW THE JUDGE HAS SUBMITTED A SCORE
					submitted: ( score, i ) => {
						var div = $( '#' + judges.name[ i ] );
						if( ! defined( score )) { div.empty(); return; }
						var checkmark = html.div.clone().addClass( 'submitted' ).html( '&#10004;' );
						div.empty().append( checkmark );
					},
				},
				leaderboard: function( division ) {
					$( '#scoreboard' ).hide();
					$( '#leaderboard' ).show();
					$( '#order-list' ).hide();
					var round = division.current.roundId();
					var table = $( '#leaderboard-table' );
					table.empty();
					var header = html.tr.clone().append( 
						html.th.clone().html( '#' ),
						html.th.clone().html( 'Name' ),
						html.th.clone().html( 'Tech.' ),
						html.th.clone().html( 'Pres.' ),
						html.th.clone().html( 'Score' )
					);
					table.append( header );
					var placements = division.current.placements();
					placements.forEach(( athlete, i ) => {
						const decision = athlete.score.decision( round );
						var row = html.tr.clone().append(
							html.td.clone().addClass( 'num'   ).text( decision ? '' : i + 1 ),
							html.td.clone().addClass( 'name'  ).html( athlete.display.name() ),
							html.td.clone().addClass( 'tech'  ).text( decision ? '' : athlete.score.technical( round ).toFixed( 2 ) ),
							html.td.clone().addClass( 'pres'  ).text( decision ? '' : athlete.score.presentation( round ).toFixed( 2 ) ),
							html.td.clone().addClass( 'total' ).text( decision || athlete.score.total( round ).toFixed( 2 ) )
						);
						table.append( row );
					});
				},
				list: function( division ) {
					$( '#scoreboard' ).hide();
					$( '#leaderboard' ).hide();
					$( '#order-list' ).show();
					var round = division.current.roundId();
					var table = $( '#order-table' );
					table.empty();
					var header = html.tr.clone().append( 
						html.th.clone().html( '#' ),
						html.th.clone().html( 'Name' ),
					);
					table.append( header );
					var order = division.current.athletes();
					order.forEach(( athlete, i ) => {
						var row = html.tr.clone().append( 
							html.td.clone().addClass( 'num'   ).html( i + 1 ),
							html.td.clone().addClass( 'name'  ).html( athlete.display.name() ),
						);
						table.append( row );
					});
				},
				total: function( athlete, round ) {
					var div        = $( '.score' );
					var total      = athlete.score.total( round );
					div.html( total.toFixed( 2 ));
				}
			};
		</script>
	</body>
</html>
