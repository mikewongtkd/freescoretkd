<?php
	include( "../../../include/php/config.php" );
	$path = explode( '/', $_GET[ 'file' ] ?? '' );
	$filename = array_pop( $path );
	$ring_name = array_pop( $path );
	$ring = preg_match( '/^ring(\d+)$/', $ring_name ?? '', $match ) ? intval( $match[1] ) : 'staging';
	$divid = preg_match( '/^div\.(.+)\.txt$/', $filename, $match ) ? $match[1] : null;
?>
<html>
	<head>
		<title>Freestyle Division</title>
		<link href="../../../include/jquery/css/smoothness/jquery-ui.css" rel="stylesheet" />
		<link href="../../../include/bootstrap/css/bootstrap.min.css" rel="stylesheet" />
		<link href="../../../include/bootstrap/css/bootstrap-theme.min.css" rel="stylesheet" />
		<link href="../../../include/opt/codemirror/lib/codemirror.css" rel="stylesheet" />
		<link href="../../../include/css/forms/freestyle/division/editor.css" rel="stylesheet" />
		<script src="../../../include/jquery/js/jquery.js"></script>
		<script src="../../../include/jquery/js/jquery-ui.min.js"></script>
		<script src="../../../include/jquery/js/jquery.howler.min.js"></script>
		<script src="../../../include/bootstrap/js/bootstrap.min.js"></script>
		<script src="../../../include/bootstrap/add-ons/bootbox.min.js"></script>
		<script src="../../../include/bootstrap/add-ons/bootstrap-select.min.js"></script>
		<script src="../../../include/bootstrap/add-ons/bootstrap-switch.min.js"></script>
		<script src="../../../include/opt/codemirror/lib/codemirror.js"></script>
		<script src="../../../include/opt/codemirror/mode/freescore/freescore.js"></script>
		<script src="../../../include/js/freescore.js"></script>
		<meta name="viewport" content="width=device-width, initial-scale=1"></meta>

		<script>

			var sound    = {
				send      : new Howl({ urls: [ "../../../sounds/upload.mp3",   "../../../sounds/upload.ogg"   ]}),
				confirmed : new Howl({ urls: [ "../../../sounds/received.mp3", "../../../sounds/received.ogg" ]}),
				error     : new Howl({ urls: [ "../../../sounds/quack.mp3",    "../../../sounds/quack.ogg"    ]}),
				next      : new Howl({ urls: [ "../../../sounds/next.mp3",     "../../../sounds/next.ogg"   ]}),
				prev      : new Howl({ urls: [ "../../../sounds/prev.mp3",     "../../../sounds/prev.ogg"   ]}),
			};

			var athletes = {};
			$( function() {
				athletes = { textarea : document.getElementById( 'athletes' ) };
				athletes.editor = CodeMirror.fromTextArea( athletes.textarea, { lineNumbers: true, mode : 'freescore', readOnly: true });
				athletes.editor.setSize( '100%', '480' );
				athletes.editor.on( "focus", ( ev ) => { $( ".collapse.in" ).collapse( 'hide' ); });
				athletes.doc    = athletes.editor.getDoc();
				$( '.CodeMirror' ).css({ 'border-radius': '6px' });
				athletes.list = function() { return this.editor.getDoc().getValue() };
			});

			var init = {};
			var division = { name: '', description: '', judges: 5, athletes: [] };
			division.summary = function() { return this.name + ' ' + this.description; };
		</script>
		<style>
.btn-no-border {
	border: 0px; 
	background: transparent; 
	-webkit-appearance: none; 
	-webkit-box-shadow: none; 
	outline: none;
}
		</style>
	</head>
	<body>
		<p>&nbsp;</p>
		<div class="container">

			<?php include( "settings.php" ); ?>
			<?php include( "description.php" ); ?>

			<div class="panel panel-primary">
				<div class="panel-heading">
					<h4 class="panel-title" id="panel-title">List of Athletes in this Division</h4>
				</div>
				<div class="panel-body">
					<textarea id="athletes" class="panel-body"></textarea>
				</div>
				<div class="panel-footer panel-primary clearfix">
					<button type="button" id="cancel-button" class="btn btn-warning pull-left"><span class="glyphicon glyphicon-remove-sign"></span> Cancel and Exit</button>
					<div id="user-message" class="text-muted pull-left" style="margin-top: 8px;"></div>
					<button id="save-button" type="button" class="btn btn-success pull-right disabled"><span class="glyphicon glyphicon-save"></span> Save Changes</button>
					<button type="button" id="randomize-button" class="btn btn-primary pull-right disabled" style="margin-right: 30px;"><span class="glyphicon glyphicon-random"></span> Randomize Order</button>
				</div>
			</div>


		</div>
		<script>
			// ===== ENSURE ONLY ONE HEADING EDITOR IS SHOWN (EXPANDED) AT A TIME
			$( ".collapse" ).on( "show.bs.collapse", ( ev ) => { $( ".collapse.in" ).collapse( 'hide' ); });

			// ===== BEHAVIOR
			$( function() {
				var validate = {};
				let originalRoster;
				init.editAthletes = function() {
					const names = athletes.doc.getValue().split( "\n" ).map( name => name.trim() ).filter( Boolean );
					division.athletes = names.map( name => ({ name }) );
					if( originalRoster ) {
						const indices = new Map( names.map( (name, i) => [ name, i ] ) );
						const rounds = [ 'prelim', 'semfin', 'finals' ].filter( round => Array.isArray( originalRoster.order[ round ] ) );
						division.order = {};
						for( const [i, round] of rounds.entries() ) {
							division.order[ round ] = i === 0 ? names.map( (name, id) => id )
								: originalRoster.order[ round ].map( id => indices.get( originalRoster.names[ id ] ) ).filter( id => id !== undefined );
						}
						division.current = indices.get( originalRoster.names[ originalRoster.current ] );
					}
					validate.input();
				};
				athletes.editor.on( 'change', ( cm, change ) => {
					if( change.origin !== 'setValue' ) { init.editAthletes(); }
				});

				init.athletes = ( division ) => {
					const names = division.athletes.map( athlete => athlete.name );
					originalRoster = { names, order: division.order || {}, current: division.current };
					athletes.doc.setValue( names.join( "\n" ) );
				};

				validate.athletes = {};

				validate.athletes.count = function() {
					if( division.athletes.length == 0 ) { return false; }
					randomize.enable();
					return (division.athletes[ 0 ].name);
				}
				validate.athletes.unique = function() {
					var duplicates = [];
					if( division.athletes.length > 1 ) {
						var count = division.athletes
							.map( (athlete) => { return athlete.name; })
							.reduce((uniq, cur) => { uniq[ cur ] = (uniq[ cur ] || 0) + 1; return uniq; }, {});
						duplicates = Object.keys( count ).filter((a) => count[a] > 1 );
					}
					return (duplicates.length == 0);
				}

				validate.input = function() {
					save.disable();
					var ok = true;

					if( validate.athletes.count() && validate.athletes.unique()) {
						$( '#athletes' ).parent().removeClass( "panel-danger" ).addClass( "panel-primary" );

					} else if( ! validate.athletes.count() ) {
						ok = false;
						$( '#athletes' ).parent().removeClass( "panel-primary" ).addClass( "panel-danger" );
						$( '#user-message' ).html( "Not enough athletes. Please add more athletes." );

					} else if( ! validate.athletes.unique() ) {
						ok = false;
						$( '#athletes' ).parent().removeClass( "panel-primary" ).addClass( "panel-danger" );
						$( '#user-message' ).html( "Duplicate athletes. Please resolve athletes with the same name." );
					}

					if( ok && ws.readyState === WebSocket.OPEN ) {
						$( '#user-message' ).html( "" );
						save.enable();
					}
					return ok;
				};
				init.validate = validate.input;
			});

			// ===== SERVICE COMMUNICATION
			const ring = <?= json_encode( $ring ) ?>;
			const divId = <?= json_encode( $divid, JSON_HEX_TAG ) ?>;
			const ws = new WebSocket( <?= json_encode( $config->websocket( 'freestyle', $ring ), JSON_HEX_TAG ) ?> );
			let loading = divId !== null;
			var save       = { enable : function() {
				var button = $( '#save-button' );
				button.removeClass( 'disabled' );
				button.off( 'click' ).click( function() { 
					division.ring = ring;
					var request  = { data : { type : 'division', action : 'write', division : division }};
					request.json = JSON.stringify( request.data );
					sound.next.play();
					ws.send( request.json );
				});
			}, disable : function() {
				var button = $( '#save-button' );
				button.addClass( 'disabled' );
				button.off( 'click' );
			}};

			$( '#cancel-button' ).off( 'click' ).click(() => { sound.prev.play(); setTimeout( () => { window.close(); }, 500 ); });
			var randomize  = { enable : function() {
				var button = $( '#randomize-button' );
				button.removeClass( 'disabled' );
				button.off( 'click' ).click( function() {
					var list = athletes.doc.getValue().split( '\n' );
					for( var i = list.length - 1; i >= 0; i-- ) {
						var j    = Math.floor( Math.random() * (i + 1));
						var swap = list[ i ];
						list[ i ] = list[ j ];
						list[ j ] = swap;
					}
					var text = list.join( '\n' );
					athletes.doc.setValue( text );
				});

			}, disable : function() {
				var button = $( '#randomize-button' );
				button.addClass( 'disabled' );
				button.off( 'click' );
			}};

			save.disable();

			ws.onopen = function() {
				if( loading ) {
					$( '#user-message' ).text( 'Loading division…' );
					ws.send( JSON.stringify({ type: 'division', action: 'read', divid: divId }) );
				} else {
					$( () => athletes.editor.setOption( 'readOnly', false ) );
				}
			};
			ws.onmessage = function( response ) {
				var update = JSON.parse( response.data );
				const writeConflict = update.type === 'division' && update.action === 'write error' && update.division;
				if( update.error && !writeConflict ) {
					$( '#user-message' ).text( update.error );
					return;
				}

				if( update.type == 'division' ) {
					if( update.action == 'update' ) {
						const request = update.request;
						if( !loading || request?.action !== 'read' || request.divid !== divId || !update.division ) { return; }
						loading = false;
						$( () => {
							const loaded = update.division;
							division = { ...division, ...loaded };
							init.settings( division );
							init.description( division );
							Object.assign( division, loaded );
							$( '#description-title .setting' ).text( division.description );
							$( 'title, h1' ).text( division.summary() );
							init.athletes( division );
							athletes.editor.setOption( 'readOnly', false );
							$( '#user-message' ).empty();
							init.validate();
						});

					} else if( update.action == 'write ok' ) {
						const division = update.division;
						sound.send.play();
						bootbox.alert( "Division " + division.name.toUpperCase() + " saved.", () => { window.close(); } );

					} else if( writeConflict ) {
						const division = update.division;
						sound.next.play();
						bootbox.dialog({
							title : "Division " + division.name.toUpperCase() + " already exists!",
							message: "Do you want to overwrite the existing division " + division.name.toUpperCase() + "?",
							buttons: {
								cancel : {
									label: 'Cancel',
									className: 'btn-danger',
									callback: () => { sound.prev.play(); }
								},
								confirm : {
									label: 'Overwrite',
									className: 'btn-primary',
									callback: () => {
										sound.next.play();
										var request  = { data : { type : 'division', action : 'write', overwrite: true, division : division }};
										request.json = JSON.stringify( request.data );
										ws.send( request.json );
									}
								},
								rename : {
									label: 'Save As...',
									className: 'btn-success',
									callback: () => {
										sound.next.play();
										bootbox.prompt({
											title: 'Save Division As...',
											value: division.name.toUpperCase(),
											callback: ( name ) => {
												if( name === null ) { sound.prev.play(); return; }
												sound.next.play();
												division.name = name.toLowerCase();
												var request  = { data : { type : 'division', action : 'write', division : division }};
												request.json = JSON.stringify( request.data );
												ws.send( request.json );
											}
										});
									}
								},
							},
							closeButton : false,
						});
					} else {
						console.log( update );
					}
				}
			};
			ws.onclose   = function( reason ) {
				bootbox.alert( { title: 'Network Error', message: 'An error occurred while attempting to connect to the server.', callback: function() { window.close(); }} );
			};
		</script>
	</body>
</html>
