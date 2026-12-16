import React, { useCallback, useEffect, useState } from "react";
import axios from "axios";
import { Shield, LogOut, KeyRound, Trash2 } from "lucide-react";
import "../styles/admin.css";

const root = `http://${window.location.hostname}:5000`;
const TOKEN_KEY = "adminToken";

interface AdminStudent {
  id: number;
  fullName: string;
  rollNo: number;
  standard: string;
  fees?: { amount: number }[];
  parents?: { fatherName?: string }[];
}

const errorText = (err: any, fallback: string) =>
  err?.response?.data?.error || (err?.request && !err?.response ? "The ERP server is not responding." : fallback);

const money = (value: number) =>
  `K ${value.toLocaleString(undefined, { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;

/* ---------- Sign in / first-time setup / change login ---------- */

const CredentialsForm: React.FC<{
  mode: "login" | "setup" | "change";
  token?: string;
  onToken: (token: string) => void;
  onCancel?: () => void;
}> = ({ mode, token, onToken, onCancel }) => {
  const [current, setCurrent] = useState({ username: "", password: "" });
  const [username, setUsername] = useState("");
  const [password, setPassword] = useState("");
  const [repeat, setRepeat] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const choosing = mode !== "login";

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (choosing && password !== repeat) {
      setError("The two passwords are not the same.");
      return;
    }
    setBusy(true);
    setError("");
    try {
      const body = { username, password };
      const res =
        mode === "change"
          ? await axios.put(
              `${root}/admin-auth/credentials`,
              { ...body, currentUsername: current.username, currentPassword: current.password },
              { headers: { "x-admin-token": token } }
            )
          : await axios.post(`${root}/admin-auth/${mode}`, body);
      onToken(res.data.token);
    } catch (err) {
      setError(errorText(err, "Could not sign in."));
    } finally {
      setBusy(false);
    }
  };

  return (
    <form className="admin-card admin-form" onSubmit={submit}>
      <h1><Shield size={22} /> {mode === "login" ? "Administrator" : mode === "setup" ? "Set up the administrator login" : "Change administrator login"}</h1>
      {mode === "setup" && (
        <p>Choose a name and password that are different from the normal ERP login. At least 8 characters.</p>
      )}
      {mode === "change" && (
        <>
          <label htmlFor="cur-name">Current name</label>
          <input id="cur-name" value={current.username} autoComplete="off" required
            onChange={(e) => setCurrent({ ...current, username: e.target.value })} />
          <label htmlFor="cur-pass">Current password</label>
          <input id="cur-pass" type="password" value={current.password} required
            onChange={(e) => setCurrent({ ...current, password: e.target.value })} />
        </>
      )}
      <label htmlFor="adm-name">{mode === "change" ? "New name" : "Name"}</label>
      <input id="adm-name" value={username} autoComplete="off" required onChange={(e) => setUsername(e.target.value)} />
      <label htmlFor="adm-pass">{mode === "change" ? "New password" : "Password"}</label>
      <input id="adm-pass" type="password" value={password} required autoComplete={choosing ? "new-password" : "off"}
        onChange={(e) => setPassword(e.target.value)} />
      {choosing && (
        <>
          <label htmlFor="adm-repeat">Repeat password</label>
          <input id="adm-repeat" type="password" value={repeat} required autoComplete="new-password"
            onChange={(e) => setRepeat(e.target.value)} />
        </>
      )}
      {error && <div className="admin-error" role="alert">{error}</div>}
      <button type="submit" className="admin-btn primary" disabled={busy}>
        {busy ? "Please wait..." : mode === "login" ? "Sign in" : "Save"}
      </button>
      {onCancel && <button type="button" className="admin-btn" onClick={onCancel}>Cancel</button>}
      {mode !== "change" && <a href="/">Back to the School ERP</a>}
    </form>
  );
};

/* ---------- Student list with delete ---------- */

const StudentAdmin: React.FC<{ token: string; onSignedOut: () => void }> = ({ token, onSignedOut }) => {
  const [colleges, setColleges] = useState<string[]>([]);
  const [college, setCollege] = useState("");
  const [sessions, setSessions] = useState<string[]>([]);
  const [session, setSession] = useState("");
  const [query, setQuery] = useState("");
  const [students, setStudents] = useState<AdminStudent[]>([]);
  const [target, setTarget] = useState<AdminStudent | null>(null);
  const [typed, setTyped] = useState("");
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<{ ok: boolean; text: string } | null>(null);

  const scope = useCallback(
    (extra: Record<string, unknown> = {}) => ({
      params: { college, session, ...extra },
      headers: { "x-college-name": college, "x-session": session, "x-admin-token": token },
    }),
    [college, session, token]
  );

  useEffect(() => {
    axios.get(`${root}/control/colleges`)
      .then((res) => {
        const names: string[] = (res.data || []).map((c: any) => (typeof c === "string" ? c : c.name));
        setColleges(names);
        const saved = localStorage.getItem("userCollege") || "";
        setCollege(names.includes(saved) ? saved : names.includes("svpcet") ? "svpcet" : names[0] || "");
      })
      .catch((err) => setMessage({ ok: false, text: errorText(err, "Could not load the school list.") }));
  }, []);

  useEffect(() => {
    if (!college) return;
    axios.get(`${root}/getSessions`, { params: { college }, headers: { "x-college-name": college } })
      .then((res) => {
        const years: string[] = (res.data || []).map((s: any) => s.year);
        const saved = localStorage.getItem("selectedSession") || "";
        setSessions(years);
        setSession(years.includes(saved) ? saved : years[0] || "");
      })
      .catch((err) => setMessage({ ok: false, text: errorText(err, "Could not load the sessions.") }));
  }, [college]);

  const load = useCallback(async () => {
    if (!college || !session) return;
    try {
      const res = await axios.get(`${root}/getallstudent`, scope({ query }));
      setStudents(res.data.result || []);
    } catch (err) {
      setMessage({ ok: false, text: errorText(err, "Could not load the students.") });
    }
  }, [college, session, query, scope]);

  useEffect(() => {
    const timer = setTimeout(load, 300);
    return () => clearTimeout(timer);
  }, [load]);

  const paid = (s: AdminStudent) => (s.fees || []).reduce((sum, f) => sum + (f.amount || 0), 0);
  const nameMatches = !!target && typed.trim().toLowerCase() === target.fullName.trim().toLowerCase();

  const confirmDelete = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!target || !nameMatches) return;
    setBusy(true);
    try {
      const res = await axios.delete(`${root}/delete/students`, scope({ studentId: target.id }));
      setMessage({ ok: true, text: `${target.fullName} was deleted. Backup taken first: ${res.data.backup}` });
      setTarget(null);
      await load();
    } catch (err: any) {
      if (err?.response?.status === 403) {
        onSignedOut();
        return;
      }
      setMessage({ ok: false, text: errorText(err, "The student was not deleted.") });
      setTarget(null);
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="admin-card">
      <h2>Delete a student</h2>
      <p>Only for wrong or duplicate entries. This also deletes the student's payments, marks and attendance. A backup is taken first.</p>
      <div className="admin-filters">
        {colleges.length > 1 && (
          <div>
            <label htmlFor="adm-college">School</label>
            <select id="adm-college" value={college} onChange={(e) => setCollege(e.target.value)}>
              {colleges.map((c) => <option key={c}>{c}</option>)}
            </select>
          </div>
        )}
        <div>
          <label htmlFor="adm-session">Session</label>
          <select id="adm-session" value={session} onChange={(e) => setSession(e.target.value)}>
            {sessions.map((s) => <option key={s}>{s}</option>)}
          </select>
        </div>
        <div className="grow">
          <label htmlFor="adm-search">Name or roll number</label>
          <input id="adm-search" value={query} onChange={(e) => setQuery(e.target.value)} />
        </div>
      </div>

      {message && <div className={message.ok ? "admin-ok" : "admin-error"} role="status">{message.text}</div>}

      {students.length === 0 ? (
        <p>No students found.</p>
      ) : (
        <div className="admin-table-wrap">
          <table>
            <thead>
              <tr><th>Roll No</th><th>Name</th><th>Class</th><th>Father</th><th className="num">Paid</th><th></th></tr>
            </thead>
            <tbody>
              {students.map((s) => (
                <tr key={s.id}>
                  <td>{s.rollNo}</td>
                  <td>{s.fullName}</td>
                  <td>{s.standard}</td>
                  <td>{s.parents?.[0]?.fatherName || "-"}</td>
                  <td className="num">{money(paid(s))}</td>
                  <td className="num">
                    <button type="button" className="admin-btn danger"
                      onClick={() => { setTarget(s); setTyped(""); setMessage(null); }}>
                      <Trash2 size={14} /> Delete
                    </button>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}

      {target && (
        <div className="admin-overlay" role="dialog" aria-modal="true" aria-labelledby="del-title">
          <form className="admin-card admin-form" onSubmit={confirmDelete}>
            <h2 id="del-title">Delete {target.fullName}?</h2>
            <p>Roll number {target.rollNo}, class {target.standard}, session {session}.</p>
            {paid(target) > 0 && (
              <div className="admin-error">
                {money(paid(target))} of recorded payments will also be removed from the reports.
              </div>
            )}
            <label htmlFor="del-name">Type the student's full name to confirm</label>
            <input id="del-name" value={typed} autoFocus autoComplete="off" onChange={(e) => setTyped(e.target.value)} />
            <button type="submit" className="admin-btn danger" disabled={!nameMatches || busy}>
              {busy ? "Taking backup and deleting..." : "Delete student"}
            </button>
            <button type="button" className="admin-btn" disabled={busy} onClick={() => setTarget(null)}>Cancel</button>
          </form>
        </div>
      )}
    </div>
  );
};

/* ---------- Page ---------- */

const AdminPage: React.FC = () => {
  const [token, setToken] = useState(sessionStorage.getItem(TOKEN_KEY) || "");
  const [configured, setConfigured] = useState<boolean | null>(null);
  const [changing, setChanging] = useState(false);
  const [notice, setNotice] = useState("");

  useEffect(() => {
    axios.get(`${root}/admin-auth/status`)
      .then((res) => setConfigured(res.data.configured))
      .catch((err) => setNotice(errorText(err, "Could not reach the ERP server.")));
  }, []);

  const signIn = (newToken: string) => {
    sessionStorage.setItem(TOKEN_KEY, newToken);
    setToken(newToken);
    setConfigured(true);
    setChanging(false);
    setNotice("");
  };

  const signOut = (text = "") => {
    sessionStorage.removeItem(TOKEN_KEY);
    setToken("");
    setChanging(false);
    setNotice(text);
  };

  const logout = async () => {
    await axios.post(`${root}/admin-auth/logout`, {}, { headers: { "x-admin-token": token } }).catch(() => undefined);
    signOut();
  };

  if (!token || !configured) {
    return (
      <div className="admin-page centered">
        {notice && <div className="admin-error" role="alert">{notice}</div>}
        {configured !== null && (
          <CredentialsForm key={String(configured)} mode={configured ? "login" : "setup"} onToken={signIn} />
        )}
      </div>
    );
  }

  return (
    <div className="admin-page">
      <header>
        <h1><Shield size={22} /> Administrator</h1>
        <div>
          <button className="admin-btn" onClick={() => setChanging(true)}><KeyRound size={14} /> Change login</button>
          <button className="admin-btn" onClick={logout}><LogOut size={14} /> Sign out</button>
        </div>
      </header>
      {changing ? (
        <CredentialsForm mode="change" token={token} onToken={signIn} onCancel={() => setChanging(false)} />
      ) : (
        <StudentAdmin token={token} onSignedOut={() => signOut("Signed out after one hour without use. Please sign in again.")} />
      )}
    </div>
  );
};

export default AdminPage;
