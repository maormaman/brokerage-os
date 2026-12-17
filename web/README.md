# Brokerage OS web app

React + Vite single-page app on top of the Supabase backend in `../supabase`. It talks to Supabase directly with the
publishable key; row level security decides what each signed-in user can see.

- `npm install && npm run dev` runs it locally at http://localhost:5173
- `npm run build` writes a static site to `dist/`
- Pushes to `main` that touch `web/` deploy it to GitHub Pages (`.github/workflows/pages.yml`)

Screens: dashboard, deal pipeline (drag cards between stages), listings, properties and spaces, tenant requirements
(with spaces that fit), contacts and companies, plus notes and logged calls on every record.

"Try the demo" signs in as `demo.owner@example.test`, a member of the synthetic "Demo Brokerage" organization only.
Status changes go through the `change_status` RPC so history and business rules apply.
