/**
 * Separate administrator login used by the /admin page.
 * It is independent of the normal ERP users. The name and a salted hash of the
 * password are kept in backend/admin_credentials.json (never committed to git).
 * Forgotten password: delete that file and open /admin again to choose a new one.
 */
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const STORE_FILE = path.join(__dirname, '..', 'admin_credentials.json');
const SESSION_MS = 60 * 60 * 1000; // signed out after 1 hour without use
const tokens = new Map(); // token -> expiry time

const isConfigured = () => fs.existsSync(STORE_FILE);

const hashPassword = (password, salt) => crypto.scryptSync(password, salt, 64).toString('hex');

function saveCredentials(username, password) {
  const salt = crypto.randomBytes(16).toString('hex');
  const data = { username, salt, hash: hashPassword(password, salt) };
  fs.writeFileSync(STORE_FILE, JSON.stringify(data, null, 2), { encoding: 'utf8', mode: 0o600 });
  tokens.clear();
}

function checkCredentials(username, password) {
  if (!isConfigured() || typeof username !== 'string' || typeof password !== 'string') return false;
  const stored = JSON.parse(fs.readFileSync(STORE_FILE, 'utf8'));
  const given = Buffer.from(hashPassword(password, stored.salt), 'hex');
  const passwordOk = crypto.timingSafeEqual(given, Buffer.from(stored.hash, 'hex'));
  return passwordOk && username.trim().toLowerCase() === stored.username.toLowerCase();
}

function createToken() {
  const token = crypto.randomBytes(32).toString('hex');
  tokens.set(token, Date.now() + SESSION_MS);
  return token;
}

const removeToken = (token) => tokens.delete(token);

// Express middleware: only lets a signed-in /admin user through.
function requireAdmin(req, res, next) {
  const token = req.headers['x-admin-token'];
  const expiry = token && tokens.get(token);
  if (!expiry || expiry < Date.now()) {
    if (token) tokens.delete(token);
    return res.status(403).json({ error: 'Administrator login required. Please sign in at /admin.' });
  }
  tokens.set(token, Date.now() + SESSION_MS);
  next();
}

module.exports = { isConfigured, saveCredentials, checkCredentials, createToken, removeToken, requireAdmin };
