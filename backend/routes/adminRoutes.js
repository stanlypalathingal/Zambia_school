const express = require("express");
const { PrismaClient } = require("@prisma/client");
const auth = require("../utils/adminAuth");

const router = express.Router();
const prisma = new PrismaClient();

// Returns an error message, or null when the new name and password are acceptable.
async function validateNewCredentials(username, password) {
  if (typeof username !== "string" || typeof password !== "string" || !username.trim()) {
    return "Name and password are required.";
  }
  if (password.length < 8) return "Password must have at least 8 characters.";

  const users = await prisma.user.findMany({ select: { username: true, password: true } });
  if (users.some((u) => u.username.toLowerCase() === username.trim().toLowerCase())) {
    return "This name is already used for the normal login. Choose a different name.";
  }
  if (users.some((u) => u.password === password)) {
    return "This password is already used for the normal login. Choose a different password.";
  }
  return null;
}

router.get("/admin-auth/status", (req, res) => {
  res.json({ configured: auth.isConfigured() });
});

// First use only: choose the administrator name and password.
router.post("/admin-auth/setup", async (req, res) => {
  try {
    const { username, password } = req.body;
    const problem = await validateNewCredentials(username, password);
    if (auth.isConfigured()) {
      return res.status(409).json({ error: "The administrator login is already set up." });
    }
    if (problem) return res.status(400).json({ error: problem });
    auth.saveCredentials(username.trim(), password);
    res.status(201).json({ token: auth.createToken() });
  } catch (error) {
    console.error("Admin setup error:", error);
    res.status(500).json({ error: "Could not save the administrator login." });
  }
});

router.post("/admin-auth/login", (req, res) => {
  try {
    const { username, password } = req.body;
    if (!auth.checkCredentials(username, password)) {
      return res.status(401).json({ error: "Wrong name or password." });
    }
    res.json({ token: auth.createToken() });
  } catch (error) {
    console.error("Admin login error:", error);
    res.status(500).json({ error: "Could not check the administrator login." });
  }
});

router.post("/admin-auth/logout", (req, res) => {
  auth.removeToken(req.headers["x-admin-token"]);
  res.json({ message: "Signed out" });
});

router.put("/admin-auth/credentials", auth.requireAdmin, async (req, res) => {
  try {
    const { currentUsername, currentPassword, username, password } = req.body;
    if (!auth.checkCredentials(currentUsername, currentPassword)) {
      return res.status(401).json({ error: "Current name or password is wrong." });
    }
    const problem = await validateNewCredentials(username, password);
    if (problem) return res.status(400).json({ error: problem });
    auth.saveCredentials(username.trim(), password);
    res.json({ token: auth.createToken() });
  } catch (error) {
    console.error("Admin credential change error:", error);
    res.status(500).json({ error: "Could not change the administrator login." });
  }
});

module.exports = router;
