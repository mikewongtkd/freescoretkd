<?php
	include( "../../../include/php/config.php" );
	$url = $config->websocket( 'worldclass', 'staging', 'network' );
?>
<!doctype html>
<html lang="en">
<head>
	<meta charset="utf-8">
	<meta name="viewport" content="width=device-width, initial-scale=1">
	<title>World Class Network</title>
	<link href="../../../include/bootstrap/css/bootstrap.min.css" rel="stylesheet">
	<script src="../../../include/jquery/js/jquery.js"></script>
	<style>
		body { background: #f4f6f9; color: #23354b; }
		header { margin: 30px 0; }
		h1 { font-size: 28px; margin: 0 0 10px; }
		.panel-heading { font-weight: bold; }
		.table { background: white; table-layout: fixed; width: 100%; min-width: 720px; }
		.table td { overflow-wrap: anywhere; }
		.table > tbody > tr > td, .table > thead > tr > th { padding: 12px; }
		.label { font-size: 90%; }
		.latency { font-variant-numeric: tabular-nums; }
	</style>
</head>
<body>
	<main class="container">
		<header>
			<h1>World Class Network</h1>
			<div id="status" role="status">Connecting…</div>
		</header>
		<div id="rings"></div>
	</main>
	<script>
		const url = <?= json_encode( $url, JSON_HEX_TAG ) ?>;
		const status = $('#status');
		const rings = $('#rings');
		const colors = { strong: 'success', good: 'primary', weak: 'warning', bad: 'danger', dead: 'danger' };

		function render(devices) {
			const groups = new Map();
			for (const device of devices) {
				if (!groups.has(device.ring)) groups.set(device.ring, []);
				groups.get(device.ring).push(device);
			}
			const sections = [];
			const order = [...groups.keys()].sort((a, b) =>
				(a === 'staging' ? Infinity : a) - (b === 'staging' ? Infinity : b));
			for (const ring of order) {
				const section = $('<section class="panel panel-primary">').append(
					'<div class="panel-heading"></div><div class="table-responsive">' +
					'<table class="table"><colgroup><col style="width: 28%"><col style="width: 18%">' +
					'<col style="width: 16%"><col style="width: 16%"><col style="width: 22%"></colgroup>' +
					'<thead><tr><th>Role</th><th>Device ID</th><th>Ping health</th>' +
					'<th>Round trip</th><th>Unanswered pings</th></tr></thead><tbody></tbody></table></div>'
				);
				const members = groups.get(ring);
				const title = ring === 'staging' ? 'Staging' : 'Ring ' + ring;
				section.find('.panel-heading').text(title).append(
					$('<span class="badge pull-right">').css('padding-top', '0.4em').text(members.length)
				);
				const body = section.find('tbody');
				const judges = [ 'Referee', 'Judge 1', 'Judge 2', 'Judge 3', 'Judge 4', 'Judge 5', 'Judge 6' ];
				for (const device of members) {
					const role = isNaN(device.role) ? device.role : judges[device.role] || `Invalid Judge Role ${device.role}`;
					const health = device.latency_ms == null && device.pending <= 1 ? 'Waiting' : device.health;
					const badge = $('<span>').addClass('label label-' + (colors[health] || 'default')).text(health);
					const latency = device.latency_ms == null ? '—' : device.latency_ms + ' ms';
					body.append($('<tr>').append(
						$('<td>').text(role),
						$('<td>').text(device.cid),
						$('<td>').append(badge),
						$('<td class="latency">').text(latency),
						$('<td>').text(device.pending)
					));
				}
				sections.push(section[0]);
			}
			rings.empty().append(sections);
			status.text(devices.length + ' connected ' + (devices.length === 1 ? 'device' : 'devices') +
				' · Updated ' + new Date().toLocaleTimeString());
		}

		function connect() {
			const socket = new WebSocket(url);
			let timer;
			const request = () => {
				socket.send(JSON.stringify({ type: 'client', action: 'report' }));
				timer = setTimeout(() => socket.close(), 15000);
			};
			socket.onopen = request;
			socket.onmessage = event => {
				const message = JSON.parse(event.data);
				if (message.type === 'server' && message.action === 'ping') {
					socket.send(JSON.stringify({
						type: 'client', action: 'pong',
						server: { ping: { timestamp: message.server.timestamp } },
						client: { pong: { timestamp: new Date().toISOString() } }
					}));
				} else if (message.error) {
					clearTimeout(timer);
					rings.empty();
					status.text(message.error);
				} else if (message.request?.action === 'report' && Array.isArray(message.report?.devices)) {
					clearTimeout(timer);
					render(message.report.devices);
					timer = setTimeout(request, 5000);
				}
			};
			socket.onclose = () => {
				clearTimeout(timer);
				rings.empty();
				status.text('Disconnected. Reconnecting…');
				setTimeout(connect, 3000);
			};
		}
		connect();
	</script>
</body>
</html>
