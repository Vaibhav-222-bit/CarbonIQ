import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { randomBytes } from 'node:crypto';
import { spawn, spawnSync } from 'node:child_process';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const runtime = path.join(root, '.local-runtime');
const bin = path.join(runtime, 'node_modules/@embedded-postgres/windows-x64/native/bin');
const data = path.join(runtime, 'pgdata');
const configFile = path.join(runtime, 'credentials.json');
const pidFile = path.join(runtime, 'services.json');
const random = () => randomBytes(32).toString('hex');
function run(exe, args) {
  const log = fs.openSync(path.join(runtime, 'setup.log'), 'a');
  const result = spawnSync(exe, args, { windowsHide: true, stdio: ['ignore', log, log] });
  fs.closeSync(log);
  if (result.status !== 0) throw new Error(result.error?.message || 'Setup failed. See .local-runtime/setup.log');
}
function read(file) { return JSON.parse(fs.readFileSync(file, 'utf8')); }
function write(file, value) { fs.writeFileSync(file, JSON.stringify(value, null, 2), { mode: 0o600 }); }
function alive(pid) { try { process.kill(pid, 0); return true; } catch { return false; } }
function pgRunning() {
  return spawnSync(path.join(bin, 'pg_ctl.exe'), ['-D', data, 'status'], { windowsHide: true, stdio: 'ignore' }).status === 0;
}
function launch(name, exe, args, cwd, env) {
  const log = fs.openSync(path.join(runtime, name + '.log'), 'a');
  const child = spawn(exe, args, { cwd, env: { ...process.env, ...env }, detached: true,
    windowsHide: true, stdio: ['ignore', log, log] });
  fs.closeSync(log);
  if (!child.pid) throw new Error('Could not start ' + name);
  child.unref();
  return child.pid;
}
const action = process.argv[2] || 'status';
if (action === 'status') {
  const pids = fs.existsSync(pidFile) ? read(pidFile) : {};
  for (const [name, pid] of Object.entries(pids)) console.log(name, alive(pid) ? 'running' : 'stopped');
  if (!Object.keys(pids).length) console.log('No local services recorded.');
} else if (action === 'stop') {
  if (fs.existsSync(pidFile)) {
    for (const pid of Object.values(read(pidFile))) {
      if (alive(pid)) spawnSync('taskkill.exe', ['/PID', String(pid), '/T', '/F'], { windowsHide: true });
    }
    fs.unlinkSync(pidFile);
  }
  if (pgRunning()) run(path.join(bin, 'pg_ctl.exe'), ['-D', data, '-w', 'stop']);
  console.log('Local services stopped.');
} else if (action === 'start') {
  if (!fs.existsSync(path.join(bin, 'initdb.exe'))) throw new Error('Install @embedded-postgres/windows-x64@17.12.0-beta.19 into .local-runtime first.');
  if (fs.existsSync(pidFile) && Object.values(read(pidFile)).some(alive)) throw new Error('Local services already running.');
  if (!fs.existsSync(configFile)) write(configFile, { dbPassword: random(), jwt: random(), ml: random(),
    email: 'admin@carboniq.local', password: random() });
  const c = read(configFile);
  if (!fs.existsSync(path.join(data, 'PG_VERSION'))) {
    const pw = path.join(runtime, 'init-password.tmp');
    fs.writeFileSync(pw, c.dbPassword, { mode: 0o600 });
    try { run(path.join(bin, 'initdb.exe'), ['-D', data, '-U', 'carboniq', '-A', 'scram-sha-256', '--pwfile', pw, '--encoding=UTF8']); }
    finally { fs.unlinkSync(pw); }
  }
  if (!pgRunning()) {
    run(path.join(bin, 'pg_ctl.exe'), ['-D', data, '-l', path.join(runtime, 'postgres.log'), '-o', '-h 127.0.0.1 -p 55432', '-w', 'start']);
  }
  const dart = process.env.CARBON_DART || path.join(process.env.USERPROFILE, 'develop/flutter/bin/cache/dart-sdk/bin/dart.exe');
  const python = process.env.CARBON_PYTHON || 'python.exe';
  const pids = {};
  pids.ml = launch('ml', python, ['-m', 'uvicorn', 'app:app', '--host', '127.0.0.1', '--port', '8000'], path.join(root, 'ml_service'), { ML_SECRET: c.ml });
  const apiExe = path.join(runtime, 'carbon-api-auth.exe');
  pids.api = launch('api', fs.existsSync(apiExe) ? apiExe : dart, fs.existsSync(apiExe) ? [] : ['bin/server.dart'], path.join(root, 'backend'), {
    HOST: '127.0.0.1', PORT: '8080', DATABASE_URL: `postgresql://carboniq:${c.dbPassword}@127.0.0.1:55432/postgres?sslmode=disable`,
    JWT_SECRET: c.jwt, ML_SECRET: c.ml, ML_URL: 'http://127.0.0.1:8000',
    ALLOWED_ORIGINS: 'http://localhost:8081,http://127.0.0.1:8081',
    BOOTSTRAP_EMAIL: c.email, BOOTSTRAP_PASSWORD: c.password, FACTORY_NAME: 'Local industrial workspace' });
  pids.web = launch('web', python, ['-m', 'http.server', '8081', '--bind', '127.0.0.1', '--directory', path.join(root, 'carbon_lens/build/web')], root, {});
  write(pidFile, pids);
  console.log('Starting CarbonIQ at http://127.0.0.1:8081');
} else throw new Error('Use start, stop, or status.');
