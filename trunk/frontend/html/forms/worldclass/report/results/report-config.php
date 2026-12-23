<?php
	include( __DIR__ . '/../../../../session.php' );
	include( __DIR__ . '/../../../../include/php/config.php' );

	$divid = isset( $_GET['divid'] ) ? $_GET['divid'] : null;
	$ring = isset( $_GET['ring'] ) ? $_GET['ring'] : 'staging';
	$layout = ( $_GET['layout'] ?? 'tree' ) === 'butterfly' ? 'butterfly' : 'tree';
	// Landscape paper dimensions in millimetres.
	$papers = [
		'a3' => [420, 297],
		'a4' => [297, 210],
		'letter' => [279.4, 215.9],
		'legal' => [355.6, 215.9],
		'ledger' => [431.8, 279.4]
	];
	$paper = $_GET['paper'] ?? 'letter';
	if( ! is_string( $paper ) || ! isset( $papers[$paper] )) { $paper = 'letter'; }
	[$paper_width, $paper_height] = $papers[$paper];
	$print_margin = 10;
	$print_area = [
		'width' => ($paper_width - 2 * $print_margin) * 96 / 25.4,
		'height' => ($paper_height - 2 * $print_margin) * 96 / 25.4
	];

	$results_config = [
		'url' => $config->websocket( 'worldclass', $ring ),
		'divid' => $divid,
		'ring' => $ring,
		'layout' => $layout,
		'paper' => $paper,
		'printArea' => $print_area
	];
?>
