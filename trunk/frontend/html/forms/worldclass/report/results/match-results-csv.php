<?php require __DIR__ . '/report-config.php'; ?>
<!DOCTYPE html>
<html>
	<head>
		<meta charset="utf-8">
		<title>World Class Match Results CSV</title>
	</head>
	<body>
		<p id="status" role="status">Preparing match results CSV…</p>
		<a id="download" hidden>Download match results CSV</a>
		<script type="module">
			import { consolidateDivisions, loadTournament } from './divisions.js';
			import { matchResultsCSV } from './match-results.js';

			const config = <?= json_encode( $results_config, JSON_HEX_TAG | JSON_HEX_AMP | JSON_HEX_APOS | JSON_HEX_QUOT ) ?>;
			const status = document.getElementById( 'status' );
			const download = document.getElementById( 'download' );

			loadTournament( config.url, divisions => {
				if( !download.hidden ) { return; }
				const reports = consolidateDivisions( divisions, config );
				const csv = matchResultsCSV( reports );
				download.href = URL.createObjectURL( new Blob( [csv], { type: 'text/csv;charset=utf-8' }));
				download.download = config.divid ? `match-results-${config.divid}.csv` : 'match-results.csv';
				download.hidden = false;
				status.textContent = 'Your match results CSV is ready.';
				download.click();
			}, message => { if( download.hidden ) { status.textContent = message; } });
		</script>
	</body>
</html>
