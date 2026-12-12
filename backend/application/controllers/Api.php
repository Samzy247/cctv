<?php defined('BASEPATH') OR exit('No direct script access allowed');

/**
 * Phone CCTV API. Calls: index.php/api/<method>
 * Auth: send header  X-Token: <token>  (from register/login)
 */
class Api extends CI_Controller
{
    private $user = null;
    private $online_window = 90; // seconds since last_seen to count as online

    public function __construct()
    {
        parent::__construct();
        $this->load->database();
        $this->config->load('cctv', TRUE);
    }

    // ---------- helpers ----------
    private function body()
    {
        $d = json_decode(file_get_contents('php://input'), true);
        return is_array($d) ? $d : [];
    }

    private function out($data, $code = 200)
    {
        http_response_code($code);
        header('Content-Type: application/json');
        echo json_encode($data);
        exit;
    }

    private function now($offset = 0)
    {
        return date('Y-m-d H:i:s', time() + $offset);
    }

    private function auth()
    {
        $t = $this->input->get_request_header('X-Token', TRUE);
        if (!$t) $this->out(['error' => 'Unauthorized'], 401);
        $row = $this->db->select('user_id')->get_where('tokens', ['token_hash' => hash('sha256', $t)])->row();
        if (!$row) $this->out(['error' => 'Unauthorized'], 401);
        $this->user = (object)['id' => (int)$row->user_id];
    }

    private function issue_token($user_id)
    {
        $token = bin2hex(random_bytes(32));
        $this->db->insert('tokens', [
            'user_id' => $user_id,
            'token_hash' => hash('sha256', $token),
            'created_at' => $this->now(),
        ]);
        return $token;
    }

    private function valid_device_id($id)
    {
        return is_string($id) && preg_match('/^[a-f0-9\-]{36}$/i', $id);
    }

    private function own_device($device_id)
    {
        return $this->db->get_where('devices', [
            'device_id' => $device_id,
            'user_id' => $this->user->id,
        ])->row();
    }

    // ---------- account ----------
    public function register()
    {
        $b = $this->body();
        $email = strtolower(trim($b['email'] ?? ''));
        $pw = (string)($b['password'] ?? '');
        if (!filter_var($email, FILTER_VALIDATE_EMAIL) || strlen($pw) < 6) {
            $this->out(['error' => 'Valid email and a password of 6+ characters required'], 422);
        }
        if ($this->db->get_where('users', ['email' => $email])->row()) {
            $this->out(['error' => 'Email already registered'], 409);
        }
        $this->db->insert('users', [
            'email' => $email,
            'password_hash' => password_hash($pw, PASSWORD_DEFAULT),
            'created_at' => $this->now(),
        ]);
        $this->out(['token' => $this->issue_token($this->db->insert_id())]);
    }

    public function login()
    {
        $b = $this->body();
        $email = strtolower(trim($b['email'] ?? ''));
        $pw = (string)($b['password'] ?? '');
        $u = $this->db->get_where('users', ['email' => $email])->row();
        if (!$u || !password_verify($pw, $u->password_hash)) {
            usleep(500000); // slow down guessing
            $this->out(['error' => 'Wrong email or password'], 401);
        }
        $this->out(['token' => $this->issue_token($u->id)]);
    }

    public function logout()
    {
        $t = $this->input->get_request_header('X-Token', TRUE);
        if ($t) $this->db->delete('tokens', ['token_hash' => hash('sha256', $t)]);
        $this->out(['ok' => true]);
    }

    // ---------- devices ----------
    public function devices_register()
    {
        $this->auth();
        $b = $this->body();
        $id = $b['device_id'] ?? '';
        if (!$this->valid_device_id($id)) $this->out(['error' => 'Bad device_id'], 422);
        $name = substr(trim($b['name'] ?? 'Device'), 0, 80);
        $role = (($b['role'] ?? '') === 'camera') ? 'camera' : 'viewer';

        $row = $this->db->get_where('devices', ['device_id' => $id])->row();
        if ($row && (int)$row->user_id !== $this->user->id) {
            $this->out(['error' => 'Device belongs to another account'], 403);
        }
        if ($row) {
            $this->db->update('devices', ['name' => $name, 'role' => $role, 'last_seen' => $this->now()], ['id' => $row->id]);
        } else {
            $this->db->insert('devices', [
                'user_id' => $this->user->id, 'device_id' => $id, 'name' => $name,
                'role' => $role, 'last_seen' => $this->now(), 'created_at' => $this->now(),
            ]);
        }
        $this->out(['ok' => true]);
    }

    public function devices_list()
    {
        $this->auth();
        $rows = $this->db->select('device_id, name, role, last_seen')
            ->order_by('role, name')->get_where('devices', ['user_id' => $this->user->id])->result();
        $cut = time() - $this->online_window;
        $list = [];
        foreach ($rows as $r) {
            $list[] = [
                'device_id' => $r->device_id,
                'name' => $r->name,
                'role' => $r->role,
                'online' => $r->last_seen && strtotime($r->last_seen) >= $cut,
            ];
        }
        $this->out(['devices' => $list]);
    }

    public function ice_config()
    {
        $this->auth();
        $this->out(['iceServers' => $this->config->item('ice_servers', 'cctv')]);
    }

    // ---------- signaling (HTTP polling) ----------
    public function signal_send()
    {
        $this->auth();
        $b = $this->body();
        $from = $b['from'] ?? '';
        $to = $b['to'] ?? '';
        $type = $b['type'] ?? '';
        if (!in_array($type, ['request', 'offer', 'answer', 'bye'], true)) $this->out(['error' => 'Bad type'], 422);
        if (!$this->valid_device_id($from) || !$this->valid_device_id($to)) $this->out(['error' => 'Bad device id'], 422);
        // both ends must belong to the authenticated account
        if (!$this->own_device($from) || !$this->own_device($to)) $this->out(['error' => 'Forbidden'], 403);

        $payload = json_encode($b['payload'] ?? null);
        if (strlen($payload) > 60000) $this->out(['error' => 'Payload too large'], 413);

        $this->db->insert('signals', [
            'from_device' => $from, 'to_device' => $to, 'type' => $type,
            'payload' => $payload, 'created_at' => $this->now(),
        ]);
        $this->out(['ok' => true]);
    }

    public function signal_poll()
    {
        $this->auth();
        $id = $this->input->get('device_id');
        if (!$this->valid_device_id($id) || !$this->own_device($id)) $this->out(['error' => 'Forbidden'], 403);

        // polling doubles as the heartbeat
        $this->db->update('devices', ['last_seen' => $this->now()], ['device_id' => $id]);

        $rows = $this->db->order_by('id', 'ASC')->limit(50)->get_where('signals', ['to_device' => $id])->result();
        $out = [];
        $ids = [];
        foreach ($rows as $r) {
            $ids[] = $r->id;
            $out[] = [
                'from_device' => $r->from_device,
                'type' => $r->type,
                'payload' => json_decode($r->payload, true),
            ];
        }
        if ($ids) $this->db->where_in('id', $ids)->delete('signals');
        if (mt_rand(1, 20) === 1) $this->db->delete('signals', ['created_at <' => $this->now(-300)]); // housekeeping

        $this->out(['signals' => $out]);
    }
}
