<?php defined('BASEPATH') OR exit('No direct script access allowed');

// ICE servers handed to the apps. Add a hosted TURN entry when you have one:
// ['urls' => 'turn:HOST:3478', 'username' => 'USER', 'credential' => 'PASS']
// Do not commit real TURN credentials to a public repo.
$config['ice_servers'] = [
    ['urls' => 'stun:stun.l.google.com:19302'],
];
