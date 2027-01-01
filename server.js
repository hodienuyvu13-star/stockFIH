// StockFIH bridge: runs the Stockfish .exe and exposes it to the chess page over HTTP.
// No npm packages needed. Requires Node.js 16+.
//
//   node server.js
//   then open http://localhost:8787
//
// Optional environment variables: PORT, STOCKFISH_PATH, THREADS, HASH_MB

const http = require('http');
const fs = require('fs');
const path = require('path');
const os = require('os');
const { spawn } = require('child_process');

const PORT = parseInt(process.env.PORT, 10) || 8787;
const THREADS = parseInt(process.env.THREADS, 10) || Math.max(1, Math.min(8, os.cpus().length - 1));
const HASH_MB = parseInt(process.env.HASH_MB, 10) || 256;
const ROOT = __dirname;

// ---------- locate the Stockfish executable ----------
function findExe() {
  if (process.env.STOCKFISH_PATH && fs.existsSync(process.env.STOCKFISH_PATH)) return process.env.STOCKFISH_PATH;
  const isExe = (f) => /^stockfish.*\.exe$/i.test(f) || (process.platform !== 'win32' && /^stockfish[^.]*$/i.test(f));
  const dirs = [ROOT, path.join(ROOT, 'stockfish')];
  try {
    for (const d of fs.readdirSync(ROOT, { withFileTypes: true })) {
      if (d.isDirectory() && /stockfish/i.test(d.name)) dirs.push(path.join(ROOT, d.name));
    }
  } catch (_) {}
  for (const d of dirs) {
    try {
      for (const f of fs.readdirSync(d, { withFileTypes: true })) {
        if (f.isFile() && isExe(f.name)) return path.join(d, f.name);
      }
    } catch (_) {}
  }
  return null;
}

// ---------- minimal UCI wrapper ----------
class Engine {
  constructor(exe) {
    this.exe = exe;
    this.proc = null;
    this.name = 'Stockfish';
    this.onLine = null;
    this.buf = '';
    this.ready = null;
  }
  start() {
    if (this.ready) return this.ready;
    this.ready = new Promise((resolve, reject) => {
      const p = spawn(this.exe, [], { stdio: ['pipe', 'pipe', 'pipe'], windowsHide: true });
      this.proc = p;
      p.on('error', (e) => { this.ready = null; this.proc = null; reject(e); });
      p.on('exit', () => {
        this.proc = null; this.ready = null;
        if (this.onLine) { const f = this.onLine; this.onLine = null; f('__exit__'); }
      });
      p.stdout.on('data', (d) => {
        this.buf += d.toString();
        let i;
        while ((i = this.buf.indexOf('\n')) >= 0) {
          const line = this.buf.slice(0, i).replace(/\r$/, '');
          this.buf = this.buf.slice(i + 1);
          if (line.startsWith('id name ')) this.name = line.slice(8).trim();
          if (this.onLine) this.onLine(line);
        }
      });
      p.stderr.on('data', () => {});
      const wait = (token) => new Promise((res, rej) => {
        this.onLine = (l) => { if (l === token) { this.onLine = null; res(); } else if (l === '__exit__') rej(new Error('Engine exited')); };
      });
      (async () => {
        this.send('uci'); await wait('uciok');
        this.send(`setoption name Threads value ${THREADS}`);
        this.send(`setoption name Hash value ${HASH_MB}`);
        this.send('isready'); await wait('readyok');
        resolve();
      })().catch((e) => { this.ready = null; reject(e); });
    });
    return this.ready;
  }
  send(cmd) { if (this.proc) this.proc.stdin.write(cmd + '\n'); }
  stop() { this.send('stop'); }

  // moves: array of UCI strings from the standard start position
  search({ moves, movetime, depth, elo, multipv }) {
    return new Promise((resolve) => {
      let last = {};
      const lines = {};
      this.onLine = (line) => {
        if (line === '__exit__') { this.onLine = null; resolve({ error: 'Engine process exited' }); return; }
        if (line.startsWith('info ') && / score (cp|mate) /.test(line) && !/ (lowerbound|upperbound)/.test(line)) {
          const m = line.match(/ score (cp|mate) (-?\d+)/);
          const d = line.match(/ depth (\d+)/);
          const pv = line.match(/ pv (\S+)/);
          const mp = line.match(/ multipv (\d+)/);
          const idx = mp ? parseInt(mp[1], 10) : 1;
          lines[idx] = { kind: m[1], value: parseInt(m[2], 10), move: pv ? pv[1] : null };
          if (idx === 1) last = { kind: m[1], value: parseInt(m[2], 10), depth: d ? parseInt(d[1], 10) : last.depth, pv: pv ? pv[1] : last.pv };
        } else if (line.startsWith('bestmove')) {
          this.onLine = null;
          const bm = line.split(/\s+/)[1];
          resolve({
            bestmove: bm && bm !== '(none)' ? bm : null,
            cp: last.kind === 'cp' ? last.value : null,
            mate: last.kind === 'mate' ? last.value : null,
            depth: last.depth || 0,
            lines: Object.keys(lines).sort((a, b) => a - b).map((k) => ({
              cp: lines[k].kind === 'cp' ? lines[k].value : null,
              mate: lines[k].kind === 'mate' ? lines[k].value : null,
              move: lines[k].move,
            })),
          });
        }
      };
      this.send(`setoption name MultiPV value ${multipv || 1}`);
      this.send(`setoption name UCI_LimitStrength value ${elo ? 'true' : 'false'}`);
      if (elo) this.send(`setoption name UCI_Elo value ${elo}`);
      this.send('position startpos' + (moves.length ? ' moves ' + moves.join(' ') : ''));
      this.send(depth ? `go depth ${depth}` : `go movetime ${movetime}`);
    });
  }
}

const exePath = findExe();
const engine = exePath ? new Engine(exePath) : null;

// jobs run one at a time; a closed connection cancels its job
let chain = Promise.resolve();
let current = null;
function enqueue(job) {
  const p = chain.then(() => runJob(job));
  chain = p.catch(() => {});
  return p;
}
async function runJob(job) {
  if (job.aborted) return { aborted: true };
  await engine.start();
  current = job;
  try { return await engine.search(job.params); }
  finally { current = null; }
}

// ---------- validation ----------
const UCI_MOVE = /^[a-h][1-8][a-h][1-8][qrbn]?$/;
function parseParams(b) {
  if (!b || !Array.isArray(b.moves) || b.moves.length > 800) return null;
  if (!b.moves.every((m) => typeof m === 'string' && UCI_MOVE.test(m))) return null;
  const p = { moves: b.moves };
  if (b.depth) p.depth = Math.min(40, Math.max(1, parseInt(b.depth, 10) || 12));
  else p.movetime = Math.min(60000, Math.max(20, parseInt(b.movetime, 10) || 1000));
  if (b.elo) p.elo = Math.min(3190, Math.max(1320, parseInt(b.elo, 10) || 1320));
  if (b.multipv) p.multipv = Math.min(3, Math.max(1, parseInt(b.multipv, 10) || 1));
  return p;
}

// ---------- HTTP ----------
function cors(res) {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type');
  res.setHeader('Access-Control-Allow-Private-Network', 'true');
}
function json(res, code, obj) {
  cors(res);
  res.writeHead(code, { 'Content-Type': 'application/json' });
  res.end(JSON.stringify(obj));
}
function pageFile() {
  const pref = process.env.PAGE;
  if (pref && fs.existsSync(path.join(ROOT, pref))) return path.join(ROOT, pref);
  const files = fs.readdirSync(ROOT).filter((f) => /^StockFIH_chess_engine.*\.html$/i.test(f)).sort();
  if (files.length) return path.join(ROOT, files[files.length - 1]);
  const any = fs.readdirSync(ROOT).filter((f) => /\.html$/i.test(f));
  return any.length ? path.join(ROOT, any[0]) : null;
}

const server = http.createServer(async (req, res) => {
  const url = req.url.split('?')[0];
  if (req.method === 'OPTIONS') { cors(res); res.writeHead(204); return res.end(); }

  if (req.method === 'GET' && (url === '/' || url === '/index.html')) {
    const f = pageFile();
    if (!f) { res.writeHead(404); return res.end('No chess HTML file found next to server.js'); }
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
    return fs.createReadStream(f).pipe(res);
  }

  if (req.method === 'GET' && url === '/api/status') {
    if (!engine) return json(res, 200, { ok: false, error: 'Stockfish executable not found. Put the "stockfish" folder next to server.js.' });
    try {
      await engine.start();
      return json(res, 200, { ok: true, name: engine.name, threads: THREADS, hashMb: HASH_MB, eloMin: 1320, eloMax: 3190 });
    } catch (e) {
      return json(res, 200, { ok: false, error: 'Could not start Stockfish: ' + e.message });
    }
  }

  if (req.method === 'POST' && url === '/api/go') {
    if (!engine) return json(res, 503, { error: 'Stockfish executable not found' });
    let body = '';
    req.on('data', (d) => { body += d; if (body.length > 100000) req.destroy(); });
    req.on('end', async () => {
      let params;
      try { params = parseParams(JSON.parse(body)); } catch (_) { params = null; }
      if (!params) return json(res, 400, { error: 'Bad request' });
      const job = { params, aborted: false };
      res.on('close', () => {
        if (!res.writableEnded) { job.aborted = true; if (current === job) engine.stop(); }
      });
      try {
        const r = await enqueue(job);
        if (res.writableEnded || res.destroyed) return;
        if (r.error) return json(res, 500, r);
        json(res, 200, r);
      } catch (e) {
        if (!res.writableEnded) json(res, 500, { error: e.message });
      }
    });
    return;
  }

  if (req.method === 'GET' && url.startsWith('/textures/')) {
    const types = { '.svg': 'image/svg+xml', '.png': 'image/png', '.webp': 'image/webp', '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg' };
    const texturesRoot = path.resolve(ROOT, 'textures');
    let full = '';
    try {
      const rel = decodeURIComponent(url.slice('/textures/'.length));
      full = path.resolve(texturesRoot, rel);
    } catch (_) {}
    const ext = path.extname(full).toLowerCase();
    const ok = full.startsWith(texturesRoot + path.sep) && types[ext];
    if (!ok) { res.writeHead(404); return res.end('Not found'); }
    return fs.readFile(full, (err, data) => {
      if (err) { res.writeHead(404); return res.end('Not found'); }
      res.writeHead(200, { 'Content-Type': types[ext], 'Cache-Control': 'no-cache' });
      res.end(data);
    });
  }

  res.writeHead(404); res.end('Not found');
});

server.listen(PORT, '127.0.0.1', () => {
  console.log('StockFIH bridge running at http://localhost:' + PORT);
  console.log(exePath ? 'Stockfish: ' + exePath : 'WARNING: Stockfish executable not found (looked next to server.js and in ./stockfish).');
  console.log('Threads: ' + THREADS + ', Hash: ' + HASH_MB + ' MB');
  console.log('Press Ctrl+C to stop.');
});
process.on('exit', () => { try { if (engine && engine.proc) engine.proc.kill(); } catch (_) {} });
process.on('SIGINT', () => process.exit(0));
