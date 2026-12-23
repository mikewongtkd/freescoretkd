<?php require __DIR__ . '/report-config.php'; ?>
<!DOCTYPE html>
<html>
	<head>
		<meta charset="utf-8">
		<meta name="viewport" content="width=device-width, initial-scale=1">
		<title>World Class Results</title>
		<link href="../../../../include/bootstrap/css/bootstrap.min.css" rel="stylesheet">
		<link href="simplified.css" rel="stylesheet">
		<style>
			@page {
				size: <?= $paper_width ?>mm <?= $paper_height ?>mm;
				margin: <?= $print_margin ?>mm;
			}
		</style>
	</head>
	<body>
		<main class="container-fluid">
			<p id="report-status" role="status">Loading results…</p>
			<div id="division-issues-summary" class="alert alert-warning" hidden></div>
			<div id="report-tabular"></div>
		</main>
		<script type="module">
			import { consolidateDivisions, loadTournament } from './divisions.js';
			import { bracketConnections, bracketIssues, renderBracketIssues, renderBracket } from './bracket.js';
			import { matchResults, renderMatchResults } from './match-results.js';

			const config = <?= json_encode( $results_config, JSON_HEX_TAG | JSON_HEX_AMP | JSON_HEX_APOS | JSON_HEX_QUOT ) ?>;
			const container = document.getElementById( 'report-tabular' );
			const status = document.getElementById( 'report-status' );
			const issueSummary = document.getElementById( 'division-issues-summary' );

			loadTournament( config.url, divisions => {
				const reports = consolidateDivisions( divisions, config );
				container.replaceChildren();
				issueSummary.replaceChildren();
				issueSummary.hidden = true;
				const issueList = document.createElement( 'ul' );
				status.textContent = reports.length ? '' : 'No match divisions found.';
				for( const report of reports ) {
					const section = document.createElement( 'section' );
					section.className = 'division-results';
					section.id = `division-${report.name}`;
					const title = document.createElement( 'h3' );
					title.textContent = `${report.name.toUpperCase()}: ${report.description}`;
					const graph = bracketConnections( report );
					const warnings = renderBracketIssues( bracketIssues( report, graph ));
					section.append( title );
					if( warnings ) {
						section.append( warnings );
						const item = document.createElement( 'li' );
						const link = document.createElement( 'a' );
						link.href = `#${encodeURIComponent( section.id )}`;
						link.textContent = title.textContent;
						item.append( link );
						issueList.append( item );
					}
					section.append( renderBracket( report, graph, config.layout, config.printArea ), renderMatchResults( matchResults( report )));
					container.append( section );
				}
				if( issueList.children.length ) {
					const heading = document.createElement( 'strong' );
					heading.textContent = 'Divisions with bracket issues';
					issueSummary.append( heading, issueList );
					issueSummary.hidden = false;
				}
			}, message => { status.textContent = message; });
		</script>
	</body>
</html>
