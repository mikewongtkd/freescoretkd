<?php 
	include( __DIR__ . './../../../session.php' );
	include( __DIR__ . '/../../../include/php/config.php' ); 

	$divid   = isset( $_GET[ 'divid' ]) ? $_GET[ 'divid' ] : null;
	$ring    = isset( $_GET[ 'ring' ])  ? $_GET[ 'ring' ]  : null;
	$usatid  = isset( $_GET[ 'pacwest' ]) ? 'school' : 'usatid';
	$USATID  = isset( $_GET[ 'pacwest' ]) ? 'University' : 'USAT ID';
	$USATIDS = isset( $_GET[ 'pacwest' ]) ? 'University' : 'USAT IDs';
	if( ! isset( $ring )) { $ring = 'staging'; }
?>
<html>
	<head>
		<link href="../../../include/bootstrap/css/bootstrap.min.css" rel="stylesheet" />
		<link href="../../../include/alertify/css/alertify.min.css" rel="stylesheet" />
		<link href="../../../include/alertify/css/themes/default.min.css" rel="stylesheet" />
		<script src="../../../include/jquery/js/jquery.js"></script>
		<script src="../../../include/jquery/js/jquery-ui.min.js"></script>
		<script src="../../../include/bootstrap/js/bootstrap.min.js"></script>
		<script src="../../../include/alertify/alertify.min.js"></script>
		<script src="../../../include/js/freescore.js"></script>
		<script src="../../../include/js/forms/worldclass/form.class.js"></script>
		<script src="../../../include/js/forms/worldclass/score.class.js"></script>
		<script src="../../../include/js/forms/worldclass/athlete.class.js"></script>
		<script src="../../../include/js/forms/worldclass/division.class.js"></script>
		<style>

.division { page-break-before: avoid; page-break-inside: avoid; page-break-after: always; }
table { page-break-inside: avoid; }
table .order { width: 5%; text-align: center; padding: 4px; }
table .name { width: 60%; padding: 4px; }
table .<?= $usatid ?> { width: 35%; padding: 4px; }
table .cell4 { font-size: 9pt; width: 25%;   }
table .cell3 { font-size: 9pt; width: 33.3%; }
table .cell2 { font-size: 9pt; width: 50%;   }
td.th {
	padding-bottom: 1.8em;
	text-align: right;
}

td.th b {
	font-size: 11pt;
}
h2, h3 {
	font-size: 22pt;
}
.matchnum {
	font-size: 6pt; 
	position: absolute; 
	top: 50%; 
	right: 0.5em; 
	transform: translateX( 60% ) translateY( -5% ); 
	border: 1px solid #999; 
	background-color: white !important; 
	padding: 2px 4px 2px 4px; 
	border-radius: 8px; 
}
.forms { font-size: 7pt; }
.seed { font-size: 7pt; }
.ring { 
	width: 50%; 
	display: inline-block;
	text-align: left;
	vertical-align: top;
}
.staging {
	width: 50%;
	display: inline-block;
	text-align: right;
	vertical-align: top;
}

@page {
  counter-increment: page;
  @bottom-right {
    content: counter( page );
  }
}
		</style>
	</head>
	<body>
		<div id="report-tabular" class="container"></div>
		<script type="text/javascript">
			var tournament = <?= $tournament ?>;
			var ring       = { num : 1 };
			var ws         = new WebSocket( `<?= $config->websocket( 'worldclass', $ring ) ?>` );
			var network    = { reconnect: 0 };
			var divisions  = [];
			var pairteam   = /(?:pair|team)/i;

			network.send = data => {
					let request  = { data };
					request.json = JSON.stringify( request.data );
					ws.send( request.json );
			};

			var display = {
				bracket : {
					athlete: ( division, aid, table, col, row ) => {
						let id = `#${division.name()}-${col}-${row}`;
						if( defined( aid )) {
							let athlete  = division.athlete( aid );
							let seed     = athlete.info( 'seed' ) ? '<span class="seed">(' + Math.floor( athlete.info( 'seed' )) + ')<span class="seed">' : '';
							let form     = athlete.score( division.current.roundId()).decision.awarded();
							let decision = form?.decision?.awarded();

							if( decision ) {
								table.find( id ).html( `<s>${athlete.name()}</s>${seed} (${decision.code})` );
							} else {
								table.find( id ).html( `${athlete.name()}${seed}` );
							}

						} else {
							table.find( id ).html( '<i>BYE</i>' );

						}
					},
					line: ( division, table, line, col, row ) => {
						let color  = '1px solid #999';
						let id     = `#${division.name}-${col}-${row}`;
						table.find( id ).css( `border-${line}`, color );
					},
					tree: ( division, table, cols, rows ) => {
						let depth = (cols - 1);
						let n     = 2 ** depth;
						let div   = new Division( division );

						// ===== DRAW THE LINES
						for( let j = 0; j < rows; j++ ) {
							for( let i = 0; i < cols - 1; i++ ) {

								// Bottom lines
								let mod    = 2 ** (i + 1);
								let offset = (2 ** i) - 1;
								let draw   = j % mod == offset;

								if( draw ) { display.bracket.line( division, table, 'bottom', i, j ); }

								// Vertical lines
								mod = 2 ** (i + 2);
								let min = 2 ** i;
								let max = min * 3;
								draw = j % mod >= min && j % mod < max;

								if( draw ) { display.bracket.line( division, table, 'left', i + 1, j ); }
							}
							let mod    = 2 ** (cols - 1);
							let offset = mod - 1;

							// First place line
							if( j % mod == offset ) { display.bracket.line( division, table, 'bottom', (cols - 1), j ); }
						}

						// ===== DRAW THE MATCHES
						function mcoords( start, mnum ) {
							const depth = Math.ceil(Math.log2(parseInt( start.replace( /^ro/, '' ))));
							let x = depth - Math.floor( Math.log2( 2 ** depth - mnum )) - 1;
							let k = depth - x - 1; // Distance from the finals
							let i = mnum - 2 ** depth + 2 ** (k + 1) - 1; // Round-local match index
							let p = 0;

							for (let j = 0; j < k; j++) {
								p = 2 * p + Math.floor((i + 2 ** j) / 2 ** (j + 1)) % 2;
							}

						    let y = 2 ** (x + 1) - 1 + p * 2 ** (x + 2);
							return [ x, y ];
						}

						let start   = `ro${n}`;
						let matches = div.bracket.matches( start );
						for( let mnum = 1; mnum < n; mnum++ ) {
							let [ i, j ] = mcoords( start, mnum );
							let id       = `#${division.name}-${i}-${j}`;
							table.find( id ).html( `<div class="matchnum">Match ${mnum}</div>` ).css({ 'position' : 'relative' });
							let match  = mnum <= matches.length ? matches[ mnum - 1 ] : null;
							if( match ) {
								display.bracket.athlete( div, match.chung, table, i, j - 1 );
								display.bracket.athlete( div, match.hong,  table, i, j + 1 );
							}
						}
					}
				},
				results : {
					table : ( division, group ) => {
						const named  = { ro8: 'Quarter-Finals', ro4: 'Semi-Finals', ro2: 'Finals' };

						if( <?= $divid === null ? 'false' : "division.name != '{$divid}'" ?> ) { return; }
						if( <?= $ring  == 'staging' || $ring === null ? 'false' : "division.ring != {$ring}" ?> ) { return; }
						if( division.ring == 'staging' ) { return; }
						let calltime  = division?.time?.call ? `Report Time: ${division.time?.call}` : '';
						let starttime = division?.time?.start ? `Scheduled Start Time: ${division.time?.start}` : '';
						let summary   = `<h3>${division.name.toUpperCase()}: ${division.description}</h3>\n<div><div class="ring"><h4>Ring ${division.ring}</h4></div><div class="staging">${calltime}<br>${starttime}</div></div>`;
						let tables    = [];
						let n         = division.athletes.length;
						let rounds    = division.rounds.map( code => { let n = parseInt( code.replace( /^ro/i, '' )); return { code, name: code in named ? named[ code ] : `Round of ${2**n}`}; });
						let letter    = group ? division.name.at( -1 ).toUpperCase() : '';
						
						// ============================================================
						// SINGLE ELIMINATION BRACKET TREE
						// ============================================================
						if( rounds.find( round => round.code.match( /^ro/ ))) {
							const lister = new Intl.ListFormat( 'en', { style: 'long', type: 'conjunction' });
							let runnerup = letter && group.length == 2 ? ` The Group ${letter} runner-up is awarded 3rd place overall in the division.` : '';
							let header   = $( `<h4>Bracket</h4>` );
							let gbracket = letter ? $( `<h4>Group ${letter} Instructions</h4><p>This division has been split into ${group.length} groups: ${lister.format( group.map( div => div.name.toUpperCase()))}. The winner of this bracket advances to the Top ${group.length} Bracket ${group.length == 2 ? 'to compete for the gold and silver medal.' : 'to determine overall division placement.'}${runnerup}</p>` ) : '';
							let table    = $( '<table width="100%" />' );
							let thead    = $( '<thead />' );
							let tfoot    = $( '<thead />' );
							let tbody    = $( '<tbody />' );
							let first    = rounds.find( round => round.code.match( /^ro/ ) && division.order?.[ round.code ]);
							let size     = parseInt( first?.code?.replace( /^ro/, '' ));
							let depth    = Math.ceil( Math.log( size ) / Math.log( 2 ));
							let rows     = (size * 2) - 1;
							let cols     = depth + 1;
							let tr       = $( '<tr />' );

							for( let i = 0; i < cols; i++ ) {
								if( i < cols - 1 ) {
									let round   = rounds[ i ];
									let forms   = { count: division.forms[ round.code ].length, label: division.forms[ round.code ].map( x => { return x.match( /^draw/i ) ? 'Draw' : x; }).join( ', ' )};
									let id      = `${division.name}-${round.code}`;
									let th      = $( `<td class="cell${cols} th" id="${id}"><b>${letter ? 'Group ' : ''}${round.name}</b><br>${forms.count} form${forms.count == 1 ? '' : 's'}: ${forms.label}</td>` );
									tr.append( th );
								} else {
									let place = letter ? `<b>Winner of Group ${letter}</b><br>Advances to Top ${group.length} Bracket` : '<b>First Place</b>';
									let id    = `${division.name}-1st-place`;
									let th    = $( `<td class="cell${cols} th" id="${id}">${place}</td>` );
									tr.append( th );
								}
							}
							thead.append( tr );

							for( let j = 0; j < rows; j++ ) {
								let tr = $( '<tr />' );
								for( let i = 0; i < cols; i++ ) {
									let id = `${division.name}-${i}-${j}`;
									let td = $( `<td class="cell${cols}" id="${id}">&nbsp;</td>` );
									tr.append( td );
								}
								tbody.append( tr );
							}

							table.append( thead, tbody );

							if( letter ) {
								let tr = $( '<tr />' );
								let ddepth = Math.ceil( Math.log( group.length ) / Math.log( 2 )) + cols - 1;
								for( let i = 0; i < cols; i++ ) {
									let di      = 2**(ddepth - i);
									let dcode   = `ro${di}`;
									let dround  = { code: dcode, name: dcode in named ? named[ dcode ] : `Round of ${di}` };
									let dstr    = letter ? `<br><span class="text-small text-light">Division ${dround.name}</class>` : ''
									let th      = $( `<td class="cell${cols} th">${dstr}</td>` );
									tr.append( th );
								}
								tfoot.append( tr );
								table.append( tfoot );
							}

							display.bracket.tree( division, table, cols, rows );

							tables.push( header, table );
							if( letter ) {
								tables.push( gbracket );
							}
						}

						// ============================================================
						// DIVISION LIST
						// ============================================================
						rounds.forEach( round => {
							if( ! division.order?.[ round.code ]) { return; }

							let header = $( '<h4 style="margin-top: 2em;">Participation/Call List</h4>' );
							let table = $( '<table width="100%" />' );
							let thead = $( '<thead />' );
							let tbody = $( '<tbody />' );
							if( division.description.match( pairteam )) {
								thead.append( '<tr><th class="order"><th class="name">Names</th><th class="<?= $usatid ?>"><?= $USATIDS ?></th></tr>' );
							} else {
								thead.append( '<tr><th class="order"><th class="name">Name</th><th class="<?= $usatid ?>"><?= $USATID ?></th></tr>' );
							}
							table.append( thead, tbody );

							let athletes = division.order?.[ round.code ].map( aid => division.athletes[ aid ]);

							athletes.forEach(( athlete, i ) => {
								let j        = i > 0 ? i - 1 : null;
								let k        = i < athletes.length ? i + 1 : null;
								let prev     = j === null ? null : athletes[ j ];
								let next     = k === null ? null : athletes[ k ];
								let num      = `${i + 1}.`;
								let name     = athlete.info.fullnames ? athlete.info.fullnames : athlete.name;
								let <?= $usatid ?>   = athlete?.info?.<?= $usatid ?> ? athlete.info.<?= $usatid ?> : '';
								tbody.append( `<tr><td>${num}</td><td class="name">${name}</td><td class="<?= $usatid ?>">${<?= $usatid ?>}</td></tr>` );
							});
							tables.push( header, table );
						});

						// Placement table
						let table   = $( '<table class="table" style="position: relative; left: 66.6%; right: 0; width: 33.3%"/>' );
						let thead   = $( '<thead />' );
						let tbody   = $( '<tbody />' );

						thead.append( '<tr><th class="order">Place</th><th>Name</th></tr>' );

						if( letter ) {
							tbody.append( '<tr><td class="order">Advances</td><td>&nbsp;</td></tr>' );
							if( group.length == 2 ) {
								tbody.append( '<tr><td class="order">3rd</td><td>&nbsp;</td></tr>' );
							}

						} else {
							tbody.append( '<tr><td class="order">1st</td><td>&nbsp;</td></tr>' );
							tbody.append( '<tr><td class="order">2nd</td><td>&nbsp;</td></tr>' );
							if( n > 2 ) { tbody.append( '<tr><td class="order">3rd</td><td>&nbsp;</td></tr>' ); }
							if( n > 3 ) { tbody.append( '<tr><td class="order">3rd</td><td>&nbsp;</td></tr>' ); }

						}
						tbody.append( '<tr><td class="order">&nbsp;</td><td>&nbsp;</td></tr>' );

						table.append( thead, tbody );
						tables.push( table );

						let container = $( '<div class="division" />' );
						container.append( summary, tables );

						$( '#report-tabular' ).append( container );
					}
				}
			};

			var handle = {
				tournament : {
					read : update => {
						const groups = new Map();
						const entries = update.divisions.map( division => {
							const isGroup = /\bgroup\b/i.test( division.description ) && /[a-z]$/i.test( division.name );
							const base = isGroup ? division.name.slice( 0, -1 ) : division.name;
							return { division, isGroup, base };
						});
						const stages = new Map();
						for( const { isGroup, base } of entries ) {
							if( !isGroup ) stages.set( base.toLowerCase(), base );
						}
						const compare = ( a, b ) => a < b ? -1 : a > b ? 1 : 0;
						const keyFor = entry => stages.get( entry.base.toLowerCase() ) ?? entry.base;
						entries.sort(( a, b ) => compare( keyFor( a ), keyFor( b )) ||
							compare( a.isGroup, b.isGroup ) || compare( a.division.name, b.division.name ));
						for( const { division, isGroup, base } of entries ) {
							if( !isGroup ) continue;
							const key = base.toLowerCase();
							if( !groups.has( key )) groups.set( key, [] );
							groups.get( key ).push( division );
						}
						$( '#report-tabular' ).empty();
						entries.forEach(({ division, isGroup, base }) => {
							const group = isGroup ? groups.get( base.toLowerCase() ) : null;
							display.results.table( division, group ); 
						});
					}
				}
			};

			ws.onerror = network.error = () => {
				setTimeout( function() { location.reload(); }, 15000 ); // Attempt to reconnect every 15 seconds
			};

			ws.onopen = network.connect = () => {
				network.send({ type : 'tournament', action : 'read' });
			};

			ws.onmessage = network.message = response => {
				let update  = JSON.parse( response.data );
				let request = update.request;
				console.log( update );

        if( update.action == 'ping' ) { return; }
				let type = request.type;
				if( ! (type in handle)) { alertify.error( `No handler for ${type} object` ); console.log( update ); return; }
				let action = request.action;
				if( ! (action in handle[ type ])) { alertify.error( `No handler for ${action} action` ); console.log( update ); return; }

				handle[ type ][ action ]( update );
			};

			// ===== TRY TO RECONNECT IF WEBSOCKET CLOSES
			ws.onclose = network.close = () => {
				if( network.reconnect < 10 ) { // Give 10 attempts to reconnect
					// Try to reconnect in 3 seconds
					setTimeout(() => {
						if( network.reconnect == 0 ) { alertify.error( 'Network error. Trying to reconnect.' ); }
						network.reconnect++;
						ws = new WebSocket( `<?= $config->websocket( 'worldclass' ) ?>/${tournament.db}/${ring.num}/computer+operator` ); 
						
						ws.onerror   = network.error;
						ws.onmessage = network.message;
						ws.onclose   = network.close;
					}, 3000 );
				}
			};

		</script>
	</body>
</html>
