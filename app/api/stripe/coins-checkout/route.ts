import { NextRequest, NextResponse } from 'next/server'
import Stripe from 'stripe'
import { COIN_PACKS } from '../../../../lib/coinPacks'
import { getRequestUser } from '../../../../lib/requireUser'

const stripe = new Stripe(process.env.STRIPE_SECRET_KEY ?? '', {
  apiVersion: '2026-05-27.dahlia',
})

export async function POST(req: NextRequest) {
  try {
    const user = await getRequestUser(req)
    if (!user) return NextResponse.json({ error: 'Please sign in.' }, { status: 401 })

    const { priceId } = await req.json()
    if (typeof priceId !== 'string' || !Object.hasOwn(COIN_PACKS, priceId)) {
      return NextResponse.json({ error: 'Unknown coin pack.' }, { status: 400 })
    }
    const coins = COIN_PACKS[priceId]

    const session = await stripe.checkout.sessions.create({
      mode: 'payment',
      line_items: [{ price: priceId, quantity: 1 }],
      success_url: `${process.env.NEXT_PUBLIC_SITE_URL}/shop?success=true&coins=${coins}`,
      cancel_url: `${process.env.NEXT_PUBLIC_SITE_URL}/shop?cancelled=true`,
      metadata: { kind: 'coins', supabase_user_id: user.id, coins: String(coins) },
    })

    return NextResponse.json({ url: session.url })
  } catch (err) {
    console.error('Coin checkout error:', err)
    return NextResponse.json({ error: 'Could not start checkout.' }, { status: 500 })
  }
}
