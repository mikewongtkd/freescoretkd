import { roundName, punitiveDecision } from './divisions.js';

export const matchColumns = [
	'Division Round', 'Match', 'Chung Name', 'Chung USATID', 'Chung Score', 'Chung TB1', 'Chung TB2',
	'Hong Name', 'Hong USATID', 'Hong Score', 'Hong TB1', 'Hong TB2', 'Winner'
];

function numeric( value ) {
	return value !== '' && value != null && Number.isFinite( Number( value )) ? Number( value ) : null;
}

function format( value ) {
	return value == null ? '' : value.toFixed( 2 );
}

function playerResult( player, match ) {
	const athlete = player.athlete;
	const score = athlete?.scores?.[ match.code ];
	const decision = punitiveDecision( score );
	const complete = Number( score?.complete ) === 1 || (score?.complete == null && Boolean( match.winner ));

	return {
		name: athlete?.name || (player.bye ? 'BYE' : ''),
		usatid: athlete?.info?.usatid ?? athlete?.usatid ?? '',
		decision: decision || '',
		total: complete && !decision ? numeric( score?.adjusted?.total ) : null,
		tb1: numeric( score?.tb?.[ 0 ] ?? score?.adjusted?.presentation ),
		tb2: numeric( score?.tb?.[ 1 ] ?? score?.total )
	};
}

export function matchResults( report ) {
	const results = [];
	for( const stage of report.stages ) {
		for( const round of stage.rounds ) {
			for( const match of round.matches ) {
				if( !match.recorded ) { continue; }
				const chung = playerResult( match.chung, match );
				const hong = playerResult( match.hong, match );
				const tied = chung.total !== null && hong.total !== null && chung.total === hong.total;
				const tiedTB1 = tied && chung.tb1 !== null && hong.tb1 !== null && chung.tb1 === hong.tb1;
				const fields = player => [
					player.name, player.usatid, player.decision || format( player.total ),
					tied ? format( player.tb1 ) : '', tiedTB1 ? format( player.tb2 ) : ''
				];
				results.push({
					size: match.divisionSize, letter: match.letter, number: match.number, winner: match.winner,
					cells: [ roundName( match.divisionSize ), `Match ${match.number}`,
						...fields( chung ), ...fields( hong ), match.winner ]
				});
			}
		}
	}
	return results.sort( ( a, b ) => b.size - a.size || a.letter.localeCompare( b.letter ) ||
		a.number.localeCompare( b.number, undefined, { numeric: true } ));
}

export function renderMatchResults( results ) {
	const table = document.createElement( 'table' );
	table.className = 'table table-striped table-condensed match-results';
	const head = table.createTHead().insertRow();
	for( const column of matchColumns ) {
		const th = document.createElement( 'th' );
		th.scope = 'col';
		th.textContent = column;
		head.append( th );
	}
	const body = table.createTBody();
	for( const result of results ) {
		const row = body.insertRow();
		result.cells.forEach( ( value, i ) => {
			const cell = row.insertCell();
			if( (i === 2 || i === 7) && result.winner && value && value !== 'BYE' ) {
				const winner = result.winner === (i === 2 ? 'Chung' : 'Hong');
				const name = document.createElement( winner ? 'strong' : 's' );
				name.textContent = value;
				cell.append( name );
			} else { cell.textContent = value; }
		});
	}
	return table;
}

export function matchResultsCSV( reports ) {
	// A division identifier is required when the export contains multiple reports.
	const rows = [['Division', ...matchColumns]];
	for( const report of reports ) {
		for( const result of matchResults( report )) { rows.push( [report.name.toUpperCase(), ...result.cells] ); }
	}
	const escape = value => {
		const text = String( value ?? '' );
		return /[",\r\n]/.test( text ) ? '"' + text.replace( /"/g, '""' ) + '"' : text;
	};
	return rows.map( row => row.map( escape ).join( ',' ) ).join( '\r\n' ) + '\r\n';
}
