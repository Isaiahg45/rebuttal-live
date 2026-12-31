import { createClient } from '@supabase/supabase-js'
import type { NextRequest } from 'next/server'

export const supabaseAdmin = createClient(
  process.env.NEXT_PUBLIC_SUPABASE_URL!,
  process.env.SUPABASE_SERVICE_ROLE_KEY!
)

/** The signed-in user, from their token. Never trust a user ID in the request body. */
export async function getRequestUser(req: NextRequest) {
  const token = req.headers.get('authorization')?.replace(/^Bearer /i, '')
  if (!token) return null
  const { data } = await supabaseAdmin.auth.getUser(token)
  return data.user
}
