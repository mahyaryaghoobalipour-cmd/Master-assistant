import { AccessToken } from 'livekit-server-sdk';

const vals = (f) => (f?.arrayValue?.values || []).map((v) => v.stringValue);

export default async function handler(req, res) {
  if (req.method !== 'POST') return res.status(405).json({ error: 'method' });
  const auth = req.headers.authorization || '';
  const roomCode = req.body?.roomCode;
  if (!auth.startsWith('Bearer ') || !/^[A-Za-z0-9_-]{3,20}$/.test(roomCode || ''))
    return res.status(400).json({ error: 'bad request' });
  const idToken = auth.slice(7);

  const url = `https://firestore.googleapis.com/v1/projects/${process.env.FIREBASE_PROJECT_ID}/databases/(default)/documents/${process.env.ROOMS_COLLECTION}/${roomCode}`;
  const r = await fetch(url, { headers: { Authorization: `Bearer ${idToken}` } });
  if (!r.ok) return res.status(403).json({ error: 'denied' });
  const doc = await r.json();

  let uid;
  try { uid = JSON.parse(Buffer.from(idToken.split('.')[1], 'base64url').toString()).sub; }
  catch { return res.status(403).json({ error: 'denied' }); }

  const players = vals(doc.fields?.playerUids);
  const removed = vals(doc.fields?.removedUids);
  if (!uid || !players.includes(uid) || removed.includes(uid))
    return res.status(403).json({ error: 'not a member' });

  const at = new AccessToken(process.env.LIVEKIT_API_KEY, process.env.LIVEKIT_API_SECRET, { identity: uid, ttl: '2h' });
  at.addGrant({ room: roomCode, roomJoin: true, canPublish: true, canSubscribe: true });
  res.json({ token: await at.toJwt(), url: process.env.LIVEKIT_URL });
}
