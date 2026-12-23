import { roundName } from './divisions.js';

const sides = ['chung', 'hong'];

// Build connections from each round to the next using the backend's match
// ordering. When results exist, athlete names also identify the actual feeder.
export function bracketConnections( report ) {
	const connections = new Map();
	const connected = new Set();
	const link = ( match, side, feeder ) => {
		if( !feeder || connected.has( feeder.key )) { return; }
		if( !connections.has( match.key )) { connections.set( match.key, {} ); }
		connections.get( match.key )[ side ] = feeder;
		connected.add( feeder.key );
	};

	for( const stage of report.stages ) {
		for( let r = 1; r < stage.rounds.length; r++ ) {
			const previous = stage.rounds[ r - 1 ].matches;
			const current = stage.rounds[ r ].matches;
			current.forEach( ( match, i ) => {
				sides.forEach( ( side, s ) => {
					const name = match[ side ].athlete?.name;
					const expected = previous[ s === 0 ? i : previous.length - i - 1 ];
					if( name ) {
						const feeder = previous.find( candidate => candidate.winnerName === name );
						if( feeder ) { link( match, side, feeder ); }
						else if( !expected?.winnerName && expected &&
							sides.some( key => expected[ key ].athlete?.name === name )) { link( match, side, expected ); }
					} else if( !match.recorded || !expected?.winnerName ) {
						link( match, side, expected );
					}
				});
			});
		}
	}

	// Group IDs are local to their files. Joining across stages must use names.
	const groupFinals = report.groups.map( group => group.rounds.at( -1 ).matches[ 0 ] );
	for( const match of report.final?.rounds[ 0 ]?.matches || [] ) {
		for( const side of sides ) {
			const name = match[ side ].athlete?.name;
			if( !name ) { continue; }
			const candidates = groupFinals.filter( feeder => feeder.winnerName === name );
			if( candidates.length === 1 ) { link( match, side, candidates[ 0 ] ); }
		}
	}

	const matches = report.stages.flatMap( stage => stage.rounds.flatMap( round => round.matches ));
	const roots = matches.filter( match => !connected.has( match.key ))
		.sort( ( a, b ) => a.divisionSize - b.divisionSize || a.letter.localeCompare( b.letter ));
	return { connections, roots, matches };
}

// Describe missing connections using the same graph that drives rendering.
export function bracketIssues( report, graph = bracketConnections( report )) {
	const issues = [];
	const linked = new Set();
	for( const feeders of graph.connections.values() ) {
		for( const feeder of Object.values( feeders )) { linked.add( feeder.key ); }
	}

	for( const stage of report.stages ) {
		for( const round of stage.rounds.slice( 1 )) {
			for( const match of round.matches ) {
				for( const side of sides ) {
					const name = match[ side ].athlete?.name;
					if( name && !graph.connections.get( match.key )?.[ side ] ) {
						issues.push( `Match ${match.number}: ${name} has no matching feeder in the previous round.` );
					}
				}
			}
		}
	}
	if( !report.grouped ) { return issues; }
	if( !report.final ) {
		issues.push( 'No Top Players bracket with match data was found for this division.' );
		return issues;
	}

	const entrants = [];
	for( const match of report.final.rounds[ 0 ].matches ) {
		for( const side of sides ) {
			const name = match[ side ].athlete?.name;
			if( name && !graph.connections.get( match.key )?.[ side ] ) {
				entrants.push( { name, match: match.number, side } );
			}
		}
	}

	const normalized = name => name.trim().replace( /\s+/g, ' ' ).toLowerCase();
	for( const group of report.groups ) {
		const final = group.rounds.at( -1 ).matches[ 0 ];
		if( linked.has( final.key )) { continue; }
		const label = `Group ${group.letter} (Match ${final.number})`;
		if( !final.winnerName ) {
			const finalists = sides.map( side => final[ side ].athlete?.name ).filter( Boolean );
			const matches = entrants.filter( entry => finalists.some( name => normalized( name ) === normalized( entry.name )));
			const detail = finalists.length ? ` Finalists: ${finalists.join( ' / ' )}.` : '';
			const advanced = matches.length ? ` Top Players entry: ${matches.map( entry => entry.name ).join( ' / ' )}.` : '';
			issues.push( `${label}: no declared winner.${detail}${advanced}` );
			continue;
		}
		const athlete = final[ final.winner.toLowerCase() ].athlete;
		const fullnames = athlete?.info?.fullnames ?? athlete?.fullnames;
		const sameName = entrants.filter( entry => normalized( entry.name ) === normalized( final.winnerName ));
		const fullNameMatches = typeof fullnames === 'string' ? entrants.filter( entry => normalized( entry.name ) === normalized( fullnames )) : [];
		if( sameName.some( entry => entry.name === final.winnerName )) {
			issues.push( `${label}: winner "${final.winnerName}" matches a Top Players entry, but the connection is ambiguous.` );
		} else if( sameName.length ) {
			issues.push( `${label}: name formatting differs: "${final.winnerName}" versus "${sameName.map( entry => entry.name ).join( ' / ' )}".` );
		} else if( fullNameMatches.length ) {
			issues.push( `${label}: abbreviated name "${final.winnerName}" versus Top Players entry "${fullNameMatches.map( entry => entry.name ).join( ' / ' )}".` );
		} else {
			const detail = fullnames ? ` (full names: ${fullnames})` : '';
			issues.push( `${label}: winner "${final.winnerName}"${detail} does not have an exact matching Top Players entry.` );
		}
	}
	for( const entrant of entrants ) {
		issues.push( `Top Players Match ${entrant.match} (${entrant.side === 'chung' ? 'Chung' : 'Hong'}): "${entrant.name}" has no unique matching group winner.` );
	}
	return issues;
}

export function renderBracketIssues( issues ) {
	if( !issues.length ) { return null; }
	const alert = element( 'div', 'alert alert-warning bracket-issues' );
	alert.setAttribute( 'role', 'alert' );
	alert.append( element( 'strong', '', 'Incomplete bracket consolidation' ));
	const list = element( 'ul', '' );
	for( const issue of issues ) { list.append( element( 'li', '', issue )); }
	alert.append( list );
	return alert;
}

export function layoutBracket( report, graph = bracketConnections( report ), mode = 'tree' ) {
	const { connections, roots, matches } = graph;
	const maxSize = Math.max( ...matches.map( match => match.divisionSize ));
	const minSize = Math.min( ...matches.map( match => match.divisionSize ));
	const sizes = [];
	for( let size = maxSize; size >= minSize; size /= 2 ) { sizes.push( size ); }

	const center = sizes.length - 1;
	const positions = new Map();
	const edges = [];
	const lane = () => ({ next: 0, positions: [] });
	function place( match, row, column ) {
		const position = { match, row, column };
		positions.set( match.key, position );
		const feeders = connections.get( match.key ) || {};
		for( const side of sides ) {
			if( feeders[ side ] ) { edges.push( { from: feeders[ side ].key, to: match.key, side } ); }
		}
		return position;
	}
	function visit( match, rows, right = false ) {
		const feeders = connections.get( match.key ) || {};
		const children = sides.map( side => feeders[ side ] ? visit( feeders[ side ], rows, right ) : rows.next++ );
		const row = (children[ 0 ] + children[ 1 ]) / 2;
		const column = sizes.indexOf( match.divisionSize );
		rows.positions.push( place( match, row, right ? 2 * center - column : column ));
		return row;
	}

	if( mode !== 'butterfly' ) {
		const rows = lane();
		for( const root of roots ) { visit( root, rows ); }
		return { sizes, positions, edges, rows: rows.next, connections };
	}

	let offset = 0;
	let orphan = 0;
	for( const root of roots ) {
		if( root.divisionSize === minSize ) {
			// The two halves have independent vertical lanes, centered on the final.
			const left = lane();
			const right = lane();
			const feeders = connections.get( root.key ) || {};
			if( feeders.chung ) { visit( feeders.chung, left ); }
			if( feeders.hong ) { visit( feeders.hong, right, true ); }
			const height = Math.max( 2, left.next, right.next );
			for( const branch of [left, right] ) {
				const shift = offset + (height - branch.next) / 2;
				for( const position of branch.positions ) { position.row += shift; }
			}
			place( root, offset + (height - 1) / 2, center );
			offset += height;
		} else {
			// Unconnected matches keep their own vertical space and their actual round.
			const rows = lane();
			visit( root, rows, orphan++ % 2 === 1 );
			for( const position of rows.positions ) { position.row += offset; }
			offset += rows.next;
		}
	}
	return {
		sizes: [...sizes, ...sizes.slice( 0, -1 ).reverse()],
		positions, edges, rows: offset, connections
	};
}

function element( type, className, text ) {
	const node = document.createElement( type );
	node.className = className;
	if( text != null ) { node.textContent = text; }
	return node;
}

export function printBracketScale( width, height, printArea ) {
	// Leave room for the division heading and the gap after the bracket.
	const availableHeight = printArea.height - 84;
	return Math.min( 1, printArea.width / width, availableHeight / height );
}

export function renderBracket( report, graph = bracketConnections( report ), mode = 'tree', printArea = { width: 960, height: 724 } ) {
	const layout = layoutBracket( report, graph, mode );
	const wrapper = element( 'div', 'bracket-scroll' );
	const bracket = element( 'div', mode === 'butterfly' ? 'bracket butterfly' : 'bracket' );
	const names = [...layout.positions.values()].flatMap( ({match}) => sides.map( side => match[ side ].athlete?.name || '' ));
	const cardWidth = Math.max( 186, ...names.map( name => name.length * 7 + 18 ));
	const columnWidth = cardWidth + 34;
	const cardHeight = 64;
	const rowHeight = 40;
	const headerHeight = 38;
	const footerHeight = report.grouped ? 54 : 8;
	const bodyHeight = layout.rows * rowHeight;
	const width = layout.sizes.length * columnWidth;
	const height = headerHeight + bodyHeight + footerHeight;
	bracket.style.width = `${width}px`;
	bracket.style.height = `${height}px`;
	bracket.style.setProperty( '--print-scale', printBracketScale( width, height, printArea ));
	wrapper.append( bracket );

	layout.sizes.forEach( ( size, i ) => {
		const heading = element( 'div', 'bracket-heading', report.grouped ? `Division ${roundName( size )}` : roundName( size ));
		heading.style.left = `${i * columnWidth}px`;
		heading.style.width = `${cardWidth}px`;
		bracket.append( heading );
		if( report.grouped ) {
			const group = size > report.topSize;
			const footer = element( 'div', 'bracket-footer' );
			footer.style.left = heading.style.left;
			footer.style.width = heading.style.width;
			footer.style.top = `${headerHeight + bodyHeight}px`;
			footer.append( element( 'div', 'stage-name', group ? 'Group Stage' : 'Top Players Stage' ),
				element( 'div', 'stage-round', roundName( group ? size / report.topSize : size )));
			bracket.append( footer );
		}
	});

	const x = position => position.column * columnWidth;
	const y = position => headerHeight + (position.row + 0.5) * rowHeight;
	function line( left, top, width, height, vertical = false ) {
		const segment = element( 'div', vertical ? 'bracket-line vertical' : 'bracket-line horizontal' );
		Object.assign( segment.style, { left: `${left}px`, top: `${top}px`,
			width: `${Math.max( 1, width )}px`, height: `${Math.max( 1, height )}px` });
		bracket.append( segment );
	}

	for( const edge of layout.edges ) {
		const from = layout.positions.get( edge.from );
		const to = layout.positions.get( edge.to );
		const rightToLeft = from.column > to.column;
		const startX = x( from ) + (rightToLeft ? 0 : cardWidth);
		const endX = x( to ) + (rightToLeft ? cardWidth : 0);
		const startY = y( from );
		const endY = y( to ) + (edge.side === 'chung' ? -2 : 18);
		const middle = (startX + endX) / 2;
		line( Math.min( startX, middle ), startY, Math.abs( middle - startX ), 1 );
		line( middle, Math.min( startY, endY ), 1, Math.abs( endY - startY ), true );
		line( Math.min( middle, endX ), endY, Math.abs( endX - middle ), 1 );
	}

	for( const position of layout.positions.values() ) {
		const { match } = position;
		const card = element( 'div', 'bracket-match' );
		Object.assign( card.style, { left: `${x( position )}px`, top: `${y( position ) - cardHeight / 2}px`,
			width: `${cardWidth}px`, height: `${cardHeight}px` });
		card.append( element( 'div', 'bracket-match-number', `Match ${match.number}` ));
		for( const side of sides ) {
			const player = match[ side ];
			const color = side === 'chung' ? 'Chung' : 'Hong';
			const feeder = layout.connections.get( match.key )?.[ side ];
			const name = player.athlete?.name || (!match.recorded && feeder?.winnerName) || (player.bye ? 'BYE' : '—');
			const row = element( 'div', `bracket-player ${side}` );
			const style = match.winner && player.athlete ? (match.winner === color ? 'strong' : 's') : 'span';
			const playerName = element( style, 'bracket-player-name', name );
			playerName.title = name;
			row.append( playerName );
			card.append( row );
		}
		bracket.append( card );
	}
	return wrapper;
}
