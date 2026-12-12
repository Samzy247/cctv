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

    public function index()
    {
        $this->out(['service' => 'phone-cctv', 'ok' => true]);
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

    // =====================================================================
    // Phase 2: events, snapshots, push alerts (ntfy)
    // =====================================================================
    private function cfg($key, $default)
    {
        $v = $this->config->item($key, 'cctv');
        return ($v === NULL || $v === FALSE) ? $default : $v;
    }

    private function snap_root()
    {
        $base = FCPATH . 'uploads/';
        if (!is_dir($base)) @mkdir($base, 0755, true);
        if (!file_exists($base . '.htaccess')) {
            @file_put_contents($base . '.htaccess',
                "<IfModule authz_core_module>\n    Require all denied\n</IfModule>\n<IfModule !authz_core_module>\n    Deny from all\n</IfModule>\n");
        }
        if (!file_exists($base . 'index.html')) @file_put_contents($base . 'index.html', '');
        $root = $base . 'snapshots/';
        if (!is_dir($root)) @mkdir($root, 0755, true);
        return $root;
    }

    private function get_topic($user_id)
    {
        $u = $this->db->select('push_topic')->get_where('users', ['id' => $user_id])->row();
        if ($u && $u->push_topic) return $u->push_topic;
        $topic = 'cctv-' . bin2hex(random_bytes(12));
        $this->db->update('users', ['push_topic' => $topic], ['id' => $user_id]);
        return $topic;
    }

    private function push_notify($user_id, $title, $message)
    {
        if (!function_exists('curl_init')) return;
        $server = rtrim($this->cfg('ntfy_server', 'https://ntfy.sh'), '/');
        $ch = curl_init($server . '/' . $this->get_topic($user_id));
        curl_setopt_array($ch, [
            CURLOPT_POST => true,
            CURLOPT_POSTFIELDS => $message,
            CURLOPT_HTTPHEADER => ['Title: ' . $title, 'Tags: warning,camera', 'Priority: high'],
            CURLOPT_RETURNTRANSFER => true,
            CURLOPT_TIMEOUT => 4,
            CURLOPT_CONNECTTIMEOUT => 3,
        ]);
        @curl_exec($ch);
        curl_close($ch);
    }

    private function remove_event_files($rows)
    {
        $root = FCPATH . 'uploads/snapshots/';
        $ids = [];
        foreach ($rows as $e) {
            $ids[] = $e->id;
            if ($e->snapshot_path && preg_match('/^\d+\/[a-f0-9]+\.jpg$/', $e->snapshot_path)) {
                $f = $root . $e->snapshot_path;
                if (is_file($f)) @unlink($f);
            }
        }
        if ($ids) $this->db->where_in('id', $ids)->delete('events');
    }

    private function housekeeping($user_id)
    {
        if (mt_rand(1, 10) !== 1) return;
        $days = (int)$this->cfg('retention_days', 7);
        $old = $this->db->select('id, snapshot_path')
            ->get_where('events', ['created_at <' => $this->now(-$days * 86400)], 200)->result();
        $this->remove_event_files($old);

        $max = (int)$this->cfg('max_events_per_user', 300);
        $count = $this->db->where('user_id', $user_id)->count_all_results('events');
        if ($count > $max) {
            $extra = $this->db->select('id, snapshot_path')->order_by('id', 'ASC')
                ->get_where('events', ['user_id' => $user_id], $count - $max)->result();
            $this->remove_event_files($extra);
        }
    }

    public function event_create()
    {
        $this->auth();
        $b = $this->body();
        $device_id = $b['device_id'] ?? '';
        $dev = $this->valid_device_id($device_id) ? $this->own_device($device_id) : null;
        if (!$dev) $this->out(['error' => 'Forbidden'], 403);
        $type = (($b['type'] ?? '') === 'sound') ? 'sound' : 'motion';

        $last = $this->db->select('created_at')->order_by('id', 'DESC')->limit(1)
            ->get_where('events', ['device_id' => $device_id])->row();
        if ($last && strtotime($last->created_at) > time() - 10) {
            $this->out(['error' => 'Too many events'], 429);
        }

        $path = null;
        if (!empty($b['snapshot'])) {
            $raw = base64_decode($b['snapshot'], true);
            if ($raw === false || strlen($raw) > 600000 || substr($raw, 0, 2) !== "\xFF\xD8") {
                $this->out(['error' => 'Bad snapshot'], 422);
            }
            $dir = $this->snap_root() . (int)$this->user->id . '/';
            if (!is_dir($dir)) @mkdir($dir, 0755, true);
            $name = bin2hex(random_bytes(12)) . '.jpg';
            if (@file_put_contents($dir . $name, $raw) === false) {
                $this->out(['error' => 'Could not save snapshot'], 500);
            }
            $path = (int)$this->user->id . '/' . $name;
        }

        $this->db->insert('events', [
            'user_id' => $this->user->id,
            'device_id' => $device_id,
            'type' => $type,
            'snapshot_path' => $path,
            'created_at' => $this->now(),
        ]);
        $id = (int)$this->db->insert_id();

        $this->push_notify($this->user->id, ucfirst($type) . ' detected', $dev->name);
        $this->housekeeping($this->user->id);
        $this->out(['ok' => true, 'id' => $id]);
    }

    public function events_list()
    {
        $this->auth();
        $before = (int)$this->input->get('before_id');
        $this->db->select('e.id, e.type, e.snapshot_path, e.created_at, d.name AS device_name')
            ->from('events e')
            ->join('devices d', 'd.device_id = e.device_id', 'left')
            ->where('e.user_id', $this->user->id);
        if ($before > 0) $this->db->where('e.id <', $before);
        $rows = $this->db->order_by('e.id', 'DESC')->limit(50)->get()->result();
        $out = [];
        foreach ($rows as $r) {
            $out[] = [
                'id' => (int)$r->id,
                'type' => $r->type,
                'device_name' => $r->device_name,
                'has_snapshot' => !empty($r->snapshot_path),
                'created_at' => $r->created_at,
            ];
        }
        $this->out(['events' => $out]);
    }

    public function snapshot_get()
    {
        $this->auth();
        $id = (int)$this->input->get('id');
        $e = $this->db->get_where('events', ['id' => $id, 'user_id' => $this->user->id])->row();
        if (!$e || !$e->snapshot_path || !preg_match('/^\d+\/[a-f0-9]+\.jpg$/', $e->snapshot_path)) {
            http_response_code(404);
            exit;
        }
        $f = FCPATH . 'uploads/snapshots/' . $e->snapshot_path;
        if (!is_file($f)) {
            http_response_code(404);
            exit;
        }
        header('Content-Type: image/jpeg');
        header('Content-Length: ' . filesize($f));
        header('Cache-Control: private, max-age=86400');
        readfile($f);
        exit;
    }

    public function event_delete()
    {
        $this->auth();
        $b = $this->body();
        $id = (int)($b['id'] ?? 0);
        $rows = $this->db->select('id, snapshot_path')->get_where('events', ['id' => $id, 'user_id' => $this->user->id])->result();
        $this->remove_event_files($rows);
        $this->out(['ok' => true]);
    }

    public function push_info()
    {
        $this->auth();
        $this->out([
            'topic' => $this->get_topic($this->user->id),
            'server' => rtrim($this->cfg('ntfy_server', 'https://ntfy.sh'), '/'),
        ]);
    }
}
