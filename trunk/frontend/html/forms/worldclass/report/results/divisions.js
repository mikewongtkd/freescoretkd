// Tournament divisions arrive as JSON from the World Class WebSocket service.
export function roundName( size ) {
	const names = { 2: 'Finals', 4: 'Semi-Finals', 8: 'Quarter-Finals' };
	return names[ size ] || `Round of ${size}`;
}

function roundSize( code ) {
	return /^ro\d+$/i.test( code ) ? Number( code.slice( 2 )) : 0;
}

function groupIdentity( division ) {
	const match = division.name.match( /^(.*)([a-z])$/i );
	return match && /\bgroup\b/i.test( division.description )
		? { base: match[ 1 ].toLowerCase(), letter: match[ 2 ].toUpperCase() } : null;
}

export function punitiveDecision( score ) {
	const code = score?.adjusted?.decision;
	if( code === 'WDR' || code === 'DSQ' ) { return code; }
	for( const form of score?.forms || [] ) {
		if( form?.decision?.disqualify != null ) { return 'DSQ'; }
		if( form?.decision?.withdraw != null ) { return 'WDR'; }
	}
	return '';
}

function advancedWinner( division, code, chung, hong ) {
	const contestants = [chung, hong].filter( player => player.athlete );
	if( contestants.length < 2 ) { return contestants[ 0 ]?.id; }
	const next = division.order?.[`ro${roundSize( code ) / 2}`];
	const advanced = contestants.filter( player => next?.some( id => id != null && String( id ) === String( player.id )));
	if( advanced.length === 1 ) { return advanced[ 0 ].id; }
	const scores = contestants.map( player => player.athlete.scores?.[ code ] );
	const decisions = scores.map( punitiveDecision );
	if( decisions.every( Boolean )) { return null; }
	if( decisions.some( Boolean ) && scores.every( (score, i) => decisions[ i ] || Number( score?.complete ) === 1 )) {
		return contestants[ decisions[ 0 ] ? 1 : 0 ].id;
	}
	if( !scores.every( score => Number( score?.complete ) === 1 )) { return null; }
	for( const value of [score => score.adjusted?.total, score => score.adjusted?.presentation, score => score.total] ) {
		const [a, b] = scores.map( value );
		if( a == null || b == null || a === '' || b === '' || !Number.isFinite( Number( a )) || !Number.isFinite( Number( b ))) { return null; }
		if( Number( a ) !== Number( b )) { return contestants[ Number( a ) > Number( b ) ? 0 : 1 ].id; }
	}
	return null;
}

function stage( division, letter = '' ) {
	const codes = new Set( [
		...Object.keys( division.order || {} ),
		...Object.keys( division.matches || {} )
	]);
	const sizes = [...codes].filter( code => division.order?.[ code ]?.length || division.matches?.[ code ]?.length )
		.map( roundSize ).filter( size => size >= 2 );
	if( !sizes.length ) { return null; }
	const size = Math.max( ...sizes );
	const rounds = [];
	let number = 1;

	for( let localSize = size; localSize >= 2; localSize /= 2 ) {
		const code = `ro${localSize}`;
		const recorded = division.matches?.[ code ];
		const matches = [];
		for( let i = 0; i < localSize / 2; i++ ) {
			const order = division.order?.[ code ];
			const calculated = !recorded?.[ i ] && order?.length
				? { chung: order[ i ] ?? null, hong: order[ localSize - i - 1 ] ?? null } : null;
			const match = recorded?.[ i ] || calculated;
			const player = side => {
				const id = match?.[ side ];
				const athlete = id == null ? null : division.athletes?.[ id ];
				return { id, athlete, bye: Boolean( match && id == null ) };
			};
			const chung = player( 'chung' );
			const hong = player( 'hong' );
			const winner = calculated ? advancedWinner( division, code, chung, hong ) : match?.winner;
			const winningSide = winner == null ? '' :
				chung.athlete && String( winner ) === String( chung.id ) ? 'Chung' :
				hong.athlete && String( winner ) === String( hong.id ) ? 'Hong' : '';
			const matchNumber = number + (Number( match?.number ) || i + 1) - 1;
			matches.push({
				key: `${division.name}/${code}/${i}`, code, localSize, letter,
				number: `${letter}${matchNumber}`, recorded: Boolean( match ),
				chung, hong, winner: winningSide,
				winnerName: winningSide === 'Chung' ? chung.athlete.name :
					winningSide === 'Hong' ? hong.athlete.name : null
			});
		}
		rounds.push( { size: localSize, matches } );
		number += localSize / 2;
	}

	return { division, letter, size, rounds };
}

// Assemble the group divisions and the unsuffixed top-player division before
// applying filters. Group and top-player stages may run in different rings.
export function consolidateDivisions( divisions, { divid = null, ring = 'staging' } = {} ) {
	const bundles = new Map();
	const groupBases = new Set( divisions.map( groupIdentity ).filter( Boolean ).map( group => group.base ));
	for( const division of divisions ) {
		const group = groupIdentity( division );
		const name = division.name.toLowerCase();
		const suffix = name.match( /^(.*?)(?:[-_.]?(?:top|final|[a-z]))$/ );
		const topStage = !group && /\b(?:top\s+(?:\d+\s+)?players?|final\s+stage)\b/i.test( division.description );
		let key = group ? group.base : name;
		if( topStage && !groupBases.has( name ) && groupBases.has( suffix?.[ 1 ] )) {
			key = suffix[ 1 ];
		}
		if( !bundles.has( key )) { bundles.set( key, { name: key, groups: [], final: null }); }
		const bundle = bundles.get( key );
		if( group ) { bundle.groups.push( { division, letter: group.letter } ); }
		else { bundle.final = division; }
	}

	const reports = [];
	for( const bundle of bundles.values() ) {
		const sources = [...bundle.groups.map( group => group.division ), bundle.final].filter( Boolean );
		if( divid && bundle.name !== divid.toLowerCase() &&
			!sources.some( division => division.name.toLowerCase() === divid.toLowerCase() )) { continue; }
		if( ring !== 'staging' && ring != null && !sources.some( division => String( division.ring ) === String( ring ))) { continue; }

		const groups = bundle.groups.sort( ( a, b ) => a.letter.localeCompare( b.letter ))
			.map( group => stage( group.division, group.letter ) ).filter( Boolean );
		const final = bundle.final ? stage( bundle.final ) : null;
		if( !groups.length && !final ) { continue; }
		const grouped = bundle.groups.length > 0;
		const topSize = grouped ? Math.max( 2 ** Math.ceil( Math.log2( bundle.groups.length )), final?.size || 1 ) : 1;
		const stages = [...groups, final].filter( Boolean );
		for( const current of stages ) {
			const factor = current.letter ? topSize : 1;
			for( const round of current.rounds ) {
				for( const match of round.matches ) { match.divisionSize = round.size * factor; }
			}
		}
		const description = bundle.final?.description || bundle.groups[ 0 ].division.description;
		reports.push({
			name: bundle.name,
			description: description.replace( /\s*[-–—,:]?\s*\bgroup\s+[a-z]\s*$/i, '' )
				.replace( /\s*[-–—,:]?\s*\b(?:top\s+(?:\d+\s+)?players?(?:\s+stage)?|final\s+stage)\s*$/i, '' ),
			grouped, topSize, groups, final, stages
		});
	}
	return reports.sort( ( a, b ) => a.name.localeCompare( b.name ));
}

export function loadTournament( url, onUpdate, onError ) {
	let reconnects = 0;
	function connect() {
		const socket = new WebSocket( url );
		socket.onopen = () => socket.send( JSON.stringify( { type: 'tournament', action: 'read' } ));
		socket.onmessage = event => {
			const update = JSON.parse( event.data );
			if( update.error ) { onError( update.error ); return; }
			if( Array.isArray( update.divisions ) && update.request?.type === 'tournament' && update.request.action === 'read' ) {
				reconnects = 0;
				onUpdate( update.divisions );
			}
		};
		socket.onerror = () => onError( 'Unable to connect to the World Class server.' );
		socket.onclose = () => {
			if( reconnects++ < 5 ) { setTimeout( connect, 3000 ); }
			else { onError( 'Connection closed. Reload the report to try again.' ); }
		};
	}
	connect();
}
