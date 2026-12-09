# Master Assistant

Teacher tools split out of Lernova: meeting rooms (LiveKit), exams from PDF, plans and Google Play purchase verification.

- backend/: Vercel API (token, plans, verify, heartbeat). Copy backend/.env.example and set your own keys in Vercel.
- app/lib/: Flutter screens and logic from the old Lernova teacher part (needs its own Firebase project).
- docs/: setup notes and Firestore rules.

No keys are stored in this repo.
