# Rebuttal.live

Rebuttal.live is a real-time debate platform. You join a live room, argue your side by text or voice, and an AI judge scores each argument as you make it. Winning raises your ELO and moves you up the global rankings.

**Live site:** [rebuttal.live](https://rebuttal.live)

## Features

- **Text debates:** casual, serious, competitive and random rooms, each with a timer and its own ELO stakes.
- **Voice debates:** players take timed turns, and each turn is transcribed and scored.
- **Arena:** one-on-one matchmaking where players vote on a topic and pick a side.
- **Custom challenges:** choose the topic, length and ELO stake, with an optional password.
- **Rankings:** eight tiers, from Incompetent to Rebutter.
- **Social:** buddies, direct messages, profiles and live spectating.
- **Moderation:** admin tools for removing messages and warning, kicking or banning users.

## How it works

**Real-time rooms.** A Node.js server uses Socket.IO to run rooms, timers, turns and matchmaking, so every player sees the same state.

**AI judging.** GPT-4o mini scores each argument from 0 to 30 on logic, evidence, depth and vocabulary, and returns short feedback. If the model takes longer than 10 seconds or fails, a simple length-based score is used so the debate keeps moving.

**Repeat detection.** Before calling the model, the server compares a new argument with the player's last five using Jaccard similarity. Near-identical arguments score zero without using an API call.

**ELO.** Ratings use the chess-style expected score formula, so beating a stronger opponent earns more. More serious room types have higher stakes.

**Voice.** Agora carries live audio and video, and OpenAI Whisper transcribes each turn for the judge.

## Tech stack

| Area | Tools |
| --- | --- |
| Frontend | Next.js, React, TypeScript, Tailwind CSS |
| Real-time server | Node.js, Express, Socket.IO |
| Data and auth | Supabase |
| AI | OpenAI GPT-4o mini, Whisper |
| Voice and video | Agora |
| Payments | Stripe |
| Server hosting | Railway |

## Run it locally

You need Node.js, npm and a Supabase project.

```sh
git clone https://github.com/Isaiahg45/rebuttal-live.git
cd rebuttal-live
npm install
npm install --prefix server
```

Add these to `.env.local` for the web app:

```text
NEXT_PUBLIC_SUPABASE_URL
NEXT_PUBLIC_SUPABASE_ANON_KEY
SUPABASE_SERVICE_ROLE_KEY
NEXT_PUBLIC_SITE_URL
NEXT_PUBLIC_BASE_URL
STRIPE_SECRET_KEY
STRIPE_WEBHOOK_SECRET
STRIPE_PRO_PRICE_ID
```

And these to `.env` for the real-time server:

```text
OPENAI_API_KEY
NEXT_PUBLIC_SUPABASE_URL
SUPABASE_SERVICE_ROLE_KEY
NEXT_PUBLIC_AGORA_APP_ID
AGORA_APP_CERTIFICATE
```

Then start each one in its own terminal:

```sh
node server/index.js   # real-time server on port 3001
npm run dev            # web app on port 3000
```

The web app currently points to the hosted real-time server. To use your local one, replace the Railway URL in the `app` folder with `http://localhost:3001`.

## Project structure

```text
app/      Next.js pages, components and Stripe API routes
lib/      Supabase client and ranking tiers
server/   Socket.IO server: rooms, judging, ELO and matchmaking
```
