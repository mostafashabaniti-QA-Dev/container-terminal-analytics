-- ============================================================================
-- seeds/000_seed_helpers.sql
--
-- Deterministic pseudo-random helpers. Every generated row is derived from
-- md5() of a string built out of the row's own key, so the same seed files
-- always produce byte-identical data on any machine and in any run order.
-- That is what makes the analytical results in tests/assertable at all.
-- ============================================================================

CREATE SCHEMA IF NOT EXISTS seed;

-- Uniform value in [0,1) derived from a text seed.
CREATE OR REPLACE FUNCTION seed.rnd(p_seed text) RETURNS double precision
LANGUAGE sql IMMUTABLE STRICT AS $$
    SELECT (abs(('x' || substr(md5(p_seed), 1, 8))::bit(32)::int::bigint))::double precision
           / 2147483647.0;
$$;

-- Uniform integer in [p_lo, p_hi] inclusive.
CREATE OR REPLACE FUNCTION seed.rnd_int(p_seed text, p_lo integer, p_hi integer) RETURNS integer
LANGUAGE sql IMMUTABLE STRICT AS $$
    SELECT p_lo + floor(seed.rnd(p_seed) * (p_hi - p_lo + 1))::integer;
$$;

-- Uniform numeric in [p_lo, p_hi], rounded to p_scale decimals.
CREATE OR REPLACE FUNCTION seed.rnd_num(p_seed text, p_lo numeric, p_hi numeric, p_scale integer) RETURNS numeric
LANGUAGE sql IMMUTABLE STRICT AS $$
    SELECT round((p_lo + seed.rnd(p_seed) * (p_hi - p_lo))::numeric, p_scale);
$$;

-- Pick one element of an array.
CREATE OR REPLACE FUNCTION seed.pick(p_seed text, p_values text[]) RETURNS text
LANGUAGE sql IMMUTABLE STRICT AS $$
    SELECT p_values[1 + floor(seed.rnd(p_seed) * array_length(p_values, 1))::integer];
$$;

-- A normally distributed-ish delay in minutes, biased towards small values.
CREATE OR REPLACE FUNCTION seed.delay_minutes(p_seed text, p_scale numeric) RETURNS numeric
LANGUAGE sql IMMUTABLE STRICT AS $$
    SELECT round((-ln(greatest(seed.rnd(p_seed), 0.0005)) * p_scale)::numeric, 0);
$$;
