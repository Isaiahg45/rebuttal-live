-- Coins, ELO, bets and profile changes now go through the functions below, so
-- a player can no longer edit those numbers from the browser.
-- Deploy together with the matching web app and game server.

-- 1. Remove direct write access -----------------------------------------------
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['bets', 'debate_history', 'top_arguments', 'totd_winner', 'dotm_winner', 'stats'] LOOP
    IF to_regclass('public.' || t) IS NOT NULL THEN
      EXECUTE format('REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.%I FROM anon, authenticated', t);
    END IF;
  END LOOP;
  -- Holds the list of admins. Only the game server needs it.
  IF to_regclass('public.admin_settings') IS NOT NULL THEN
    REVOKE ALL ON public.admin_settings FROM anon, authenticated;
  END IF;
END $$;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.profiles FROM anon, authenticated;
REVOKE INSERT ON public.buddies FROM anon, authenticated;

-- 2. Things a signed-in player can do to their own profile -----------------------

-- Takes coins from the caller, or stops with an error if they can't afford it.
CREATE OR REPLACE FUNCTION public.take_my_coins(p_amount integer)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  UPDATE profiles SET coins = coins - p_amount
  WHERE id = auth.uid() AND coalesce(coins, 0) >= p_amount;
  IF NOT FOUND THEN RAISE EXCEPTION 'Not enough coins. You need %.', p_amount; END IF;
END $$;

CREATE OR REPLACE FUNCTION public.claim_username(p_username text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE old_name text;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Please sign in.'; END IF;
  IF p_username !~ '^[A-Za-z0-9_]{3,16}$' OR lower(p_username) ~ '^(guest|bot_)' THEN
    RAISE EXCEPTION 'That username is not allowed.';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext(lower(p_username)));
  IF EXISTS (SELECT 1 FROM profiles WHERE lower(username) = lower(p_username) AND id <> auth.uid()) THEN
    RAISE EXCEPTION 'That username is taken.';
  END IF;
  SELECT username INTO old_name FROM profiles WHERE id = auth.uid();
  INSERT INTO profiles (id, username, elo, wins, losses, debates)
  VALUES (auth.uid(), p_username, 0, 0, 0, 0)
  ON CONFLICT (id) DO UPDATE SET username = excluded.username;
  -- Messages are stored by username, so they have to move with it. Otherwise
  -- whoever took the old name next would inherit the inbox.
  IF old_name <> p_username THEN
    UPDATE messages SET sender_username = p_username WHERE sender_username = old_name;
    UPDATE messages SET recipient_username = p_username WHERE recipient_username = old_name;
    UPDATE notifications SET recipient_username = p_username WHERE recipient_username = old_name;
    UPDATE buddies SET requester_username = p_username WHERE requester_username = old_name;
    UPDATE buddies SET recipient_username = p_username WHERE recipient_username = old_name;
    UPDATE bets SET bettor_username = p_username WHERE bettor_username = old_name;
  END IF;
END $$;

-- Deleting a profile also clears its inbox. Banned accounts can't delete and
-- start again to get around the ban.
CREATE OR REPLACE FUNCTION public.delete_my_profile()
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE me record;
BEGIN
  SELECT username, coalesce(banned, false) AS banned INTO me FROM profiles WHERE id = auth.uid();
  IF NOT FOUND THEN RETURN; END IF;
  IF me.banned THEN RAISE EXCEPTION 'This account is banned. Contact support to delete it.'; END IF;
  DELETE FROM messages WHERE me.username IN (sender_username, recipient_username);
  DELETE FROM notifications WHERE recipient_username = me.username;
  DELETE FROM buddies WHERE me.username IN (requester_username, recipient_username);
  DELETE FROM profiles WHERE id = auth.uid();
END $$;

CREATE OR REPLACE FUNCTION public.unlock_bio()
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND bio IS NOT NULL) THEN RETURN; END IF;
  PERFORM take_my_coins(50);
  UPDATE profiles SET bio = '' WHERE id = auth.uid();
END $$;

CREATE OR REPLACE FUNCTION public.save_bio(p_bio text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF p_bio IS NULL OR length(p_bio) > 400 THEN RAISE EXCEPTION 'Bios can be up to 400 characters.'; END IF;
  UPDATE profiles SET bio = p_bio WHERE id = auth.uid() AND bio IS NOT NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Unlock your bio first.'; END IF;
END $$;

CREATE OR REPLACE FUNCTION public.unlock_unlimited_buddies()
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND unlimited_buddies) THEN RETURN; END IF;
  PERFORM take_my_coins(400);
  UPDATE profiles SET unlimited_buddies = true WHERE id = auth.uid();
END $$;

-- Badges are read and written as JSON so this works whether the column is
-- text[] or jsonb.
CREATE OR REPLACE FUNCTION public.set_my_badges(p_badges jsonb)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$
  UPDATE profiles SET badges =
    (jsonb_populate_record(NULL::profiles, jsonb_build_object('badges', p_badges))).badges
  WHERE id = auth.uid();
$$;

CREATE OR REPLACE FUNCTION public.add_badge(p_badge text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE current jsonb;
BEGIN
  IF p_badge IS NULL OR length(p_badge) NOT BETWEEN 1 AND 60 THEN RAISE EXCEPTION 'Unknown badge.'; END IF;
  SELECT coalesce(nullif(to_jsonb(badges), 'null'), '[]') INTO current FROM profiles WHERE id = auth.uid() FOR UPDATE;
  IF current IS NULL THEN RAISE EXCEPTION 'Please sign in.'; END IF;
  IF current ? p_badge THEN RETURN; END IF;
  PERFORM take_my_coins(50);
  PERFORM set_my_badges(current || to_jsonb(p_badge));
END $$;

CREATE OR REPLACE FUNCTION public.remove_badge(p_badge text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE current jsonb;
BEGIN
  SELECT coalesce(nullif(to_jsonb(badges), 'null'), '[]') INTO current FROM profiles WHERE id = auth.uid() FOR UPDATE;
  PERFORM set_my_badges(current - p_badge);
END $$;

-- The first picture is free. Later ones cost 500 coins.
CREATE OR REPLACE FUNCTION public.set_avatar(p_url text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE current text;
BEGIN
  IF auth.uid() IS NULL OR strpos(p_url, '/storage/v1/object/public/avatars/' || auth.uid() || '/') = 0 THEN
    RAISE EXCEPTION 'Upload the picture first.';
  END IF;
  SELECT avatar_url INTO current FROM profiles WHERE id = auth.uid() FOR UPDATE;
  IF coalesce(current, '') <> '' THEN PERFORM take_my_coins(500); END IF;
  UPDATE profiles SET avatar_url = p_url WHERE id = auth.uid();
END $$;

CREATE OR REPLACE FUNCTION public.send_buddy_request(p_to text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE me record;
BEGIN
  SELECT username, coalesce(unlimited_buddies, false) AS unlimited INTO me FROM profiles WHERE id = auth.uid() FOR UPDATE;
  IF me.username IS NULL THEN RAISE EXCEPTION 'Please sign in.'; END IF;
  IF p_to = me.username OR NOT EXISTS (SELECT 1 FROM profiles WHERE username = p_to) THEN
    RAISE EXCEPTION 'That player was not found.';
  END IF;
  IF EXISTS (SELECT 1 FROM buddies
             WHERE (requester_username = me.username AND recipient_username = p_to)
                OR (requester_username = p_to AND recipient_username = me.username)) THEN
    RAISE EXCEPTION 'You already have a request or are already buddies.';
  END IF;
  IF NOT me.unlimited AND (SELECT count(*) FROM buddies WHERE status = 'accepted'
       AND me.username IN (requester_username, recipient_username)) >= 25 THEN
    RAISE EXCEPTION 'You''ve reached the 25 buddy limit. Buy unlimited buddies for 400 coins in the Shop.';
  END IF;
  PERFORM take_my_coins(25);
  INSERT INTO buddies (requester_username, recipient_username) VALUES (me.username, p_to);
  INSERT INTO notifications (recipient_username, type, message)
  VALUES (p_to, 'buddy_request', '🤝 ' || me.username || ' sent you a buddy request!');
END $$;

-- 3. Things only the game server and the Stripe webhook can do -------------------

CREATE OR REPLACE FUNCTION public.server_spend_coins(p_username text, p_amount integer)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF p_amount <= 0 THEN RAISE EXCEPTION 'Amount must be positive'; END IF;
  UPDATE profiles SET coins = coins - p_amount WHERE username = p_username AND coalesce(coins, 0) >= p_amount;
  RETURN FOUND;
END $$;

CREATE OR REPLACE FUNCTION public.server_apply_result(p_username text, p_elo_delta integer, p_won boolean)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$
  UPDATE profiles SET
    elo = coalesce(elo, 0) + p_elo_delta,
    wins = coalesce(wins, 0) + p_won::int,
    debates = coalesce(debates, 0) + 1
  WHERE username = p_username;
$$;

ALTER TABLE public.bets ADD COLUMN IF NOT EXISTS created_at timestamptz DEFAULT now();

-- At most 5 bets a day, so second accounts can't be used to mint coins.
CREATE OR REPLACE FUNCTION public.server_place_bet(p_username text, p_target text, p_room_id text, p_amount integer)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF p_amount NOT BETWEEN 20 AND 150 THEN RETURN false; END IF;
  PERFORM 1 FROM profiles WHERE username = p_username FOR UPDATE;
  IF (SELECT count(*) FROM bets WHERE bettor_username = p_username AND status <> 'refunded'
      AND created_at > now() - interval '1 day') >= 5 THEN RETURN false; END IF;
  IF NOT server_spend_coins(p_username, p_amount) THEN RETURN false; END IF;
  INSERT INTO bets (bettor_username, target_username, room_id, amount, status)
  VALUES (p_username, p_target, p_room_id, p_amount, 'pending');
  RETURN true;
END $$;

-- Pays winners double. With no winner (a draw, or a room that closed early)
-- everyone gets their stake back.
CREATE OR REPLACE FUNCTION public.server_settle_bets(p_room_id text, p_winner text)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$
  WITH settled AS (
    UPDATE bets SET status = CASE
      WHEN p_winner IS NULL THEN 'refunded'
      WHEN target_username = p_winner THEN 'won'
      ELSE 'lost' END
    WHERE room_id = p_room_id AND status = 'pending'
    RETURNING bettor_username, amount, status
  ), owed AS (
    SELECT bettor_username, sum(CASE status WHEN 'won' THEN amount * 2 WHEN 'refunded' THEN amount ELSE 0 END)::int AS coins
    FROM settled GROUP BY bettor_username
  )
  UPDATE profiles p SET coins = coalesce(p.coins, 0) + owed.coins
  FROM owed WHERE p.username = owed.bettor_username AND owed.coins > 0;
$$;

CREATE TABLE IF NOT EXISTS public.coin_purchases (
  session_id text PRIMARY KEY,
  user_id uuid NOT NULL,
  coins integer NOT NULL CHECK (coins > 0),
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.coin_purchases ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.coin_purchases FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.server_credit_coins(p_session_id text, p_user_id uuid, p_coins integer)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  INSERT INTO coin_purchases (session_id, user_id, coins) VALUES (p_session_id, p_user_id, p_coins)
  ON CONFLICT DO NOTHING;
  IF NOT FOUND THEN RETURN; END IF; -- already credited
  UPDATE profiles SET coins = coalesce(coins, 0) + p_coins WHERE id = p_user_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'No profile for user %', p_user_id; END IF;
END $$;

-- 4. Who may call what ----------------------------------------------------------
DO $$
DECLARE fn record;
BEGIN
  FOR fn IN
    SELECT p.oid::regprocedure AS sig, p.proname AS name
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname IN (
      'take_my_coins', 'set_my_badges',
      'server_spend_coins', 'server_apply_result', 'server_place_bet', 'server_settle_bets', 'server_credit_coins',
      'claim_username', 'delete_my_profile', 'unlock_bio', 'save_bio', 'unlock_unlimited_buddies',
      'add_badge', 'remove_badge', 'set_avatar', 'send_buddy_request')
  LOOP
    EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon, authenticated', fn.sig);
    IF fn.name LIKE 'server\_%' THEN
      EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', fn.sig);
    ELSIF fn.name NOT IN ('take_my_coins', 'set_my_badges') THEN
      EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', fn.sig);
    END IF;
  END LOOP;
END $$;

-- 5. Private messages, notifications and buddies ----------------------------------
-- These rules replace whatever is on the three tables now, so each player can
-- only see and send as themselves.
CREATE OR REPLACE FUNCTION public.my_username()
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT username FROM profiles WHERE id = auth.uid();
$$;
REVOKE EXECUTE ON FUNCTION public.my_username() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_username() TO authenticated;

DO $$
DECLARE pol record;
BEGIN
  FOR pol IN SELECT policyname, tablename FROM pg_policies
             WHERE schemaname = 'public' AND tablename IN ('messages', 'notifications', 'buddies') LOOP
    EXECUTE format('DROP POLICY %I ON public.%I', pol.policyname, pol.tablename);
  END LOOP;
END $$;
ALTER TABLE public.messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buddies ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.messages, public.notifications, public.buddies FROM anon, authenticated;

GRANT SELECT, INSERT, UPDATE (seen) ON public.messages TO authenticated;
CREATE POLICY "Read my messages" ON public.messages FOR SELECT TO authenticated
  USING ((SELECT my_username()) IN (sender_username, recipient_username));
CREATE POLICY "Send as myself" ON public.messages FOR INSERT TO authenticated
  WITH CHECK (sender_username = (SELECT my_username()));
CREATE POLICY "Mark my messages read" ON public.messages FOR UPDATE TO authenticated
  USING (recipient_username = (SELECT my_username())) WITH CHECK (recipient_username = (SELECT my_username()));

GRANT SELECT, INSERT, UPDATE (seen) ON public.notifications TO authenticated;
CREATE POLICY "Read my notifications" ON public.notifications FOR SELECT TO authenticated
  USING (recipient_username = (SELECT my_username()));
-- Players can only send these two kinds, naming themselves. Admin warnings
-- can't be faked.
CREATE POLICY "Notify a buddy" ON public.notifications FOR INSERT TO authenticated
  WITH CHECK (type IN ('challenge', 'buddy_accepted') AND length(message) <= 200
    AND strpos(message, (SELECT my_username())) > 0);
CREATE POLICY "Mark my notifications read" ON public.notifications FOR UPDATE TO authenticated
  USING (recipient_username = (SELECT my_username())) WITH CHECK (recipient_username = (SELECT my_username()));

GRANT SELECT, DELETE, UPDATE (status) ON public.buddies TO authenticated;
CREATE POLICY "See my buddies" ON public.buddies FOR SELECT TO authenticated
  USING ((SELECT my_username()) IN (requester_username, recipient_username));
CREATE POLICY "Accept requests sent to me" ON public.buddies FOR UPDATE TO authenticated
  USING (recipient_username = (SELECT my_username())) WITH CHECK (recipient_username = (SELECT my_username()));
CREATE POLICY "Remove my buddies" ON public.buddies FOR DELETE TO authenticated
  USING ((SELECT my_username()) IN (requester_username, recipient_username));
