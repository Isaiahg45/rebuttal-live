import { io, type ManagerOptions, type Socket, type SocketOptions } from 'socket.io-client'
import { supabase } from './supabase'

export const SERVER_URL =
  process.env.NEXT_PUBLIC_SOCKET_URL ?? 'https://rebuttal-live-production-3388.up.railway.app'

// Each socket gets its own ticket, which the server's HTTP endpoints ask for.
const tickets = new WeakMap<Socket, string>()

/** Connect to the game server as the signed-in user, or as a guest. */
export function connectSocket(options: Partial<ManagerOptions & SocketOptions> = {}): Socket {
  const socket = io(SERVER_URL, {
    transports: ['websocket', 'polling'],
    ...options,
    // A function, so a reconnect sends a fresh token.
    auth: async (send) => {
      const { data } = await supabase.auth.getSession()
      send({ token: data.session?.access_token ?? null })
    },
  })
  socket.on('api_ticket', (ticket: string) => tickets.set(socket, ticket))
  return socket
}

/** fetch() against the game server, proving which socket is asking. */
export async function socketFetch(socket: Socket | null, path: string, init: RequestInit = {}) {
  if (!socket) throw new Error('Not connected')
  for (let i = 0; i < 50 && !tickets.has(socket); i++) await new Promise(r => setTimeout(r, 100))
  const headers = new Headers(init.headers)
  headers.set('x-rebuttal-ticket', tickets.get(socket) ?? '')
  return fetch(`${SERVER_URL}${path}`, { ...init, headers })
}
