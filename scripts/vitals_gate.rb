# frozen_string_literal: true

# The crash and ANR gate in front of each Blokada 6 Play ramp step, applied by
# rollout-tick.yml every day. It used to live only as prose in the app-rollout
# skill, run by an agent on a desktop that could be signed out; this module is
# now the one copy of the rules, and the skill points here.
#
# Free of any network call, so PR CI covers every case
# (scripts/test-vitals-gate.rb); scripts/play_vitals.rb reads the data, in the
# same shape the support connector's play_vitals_get returns.
require "set"

module VitalsGate
  CRASH_LIMIT = 0.0109 # user-perceived crash rate, Play's bad-behavior threshold
  ANR_LIMIT = 0.0047   # user-perceived ANR rate
  RATIO = 2            # a rate at least twice the previous version's ...
  MARGIN = 0.002       # ... and at least this much above it is a regression
  MIN_USERS = 100      # per version and day, from 20% up
  # From 20% up a breach must stand for more than one user on the new version
  # (rate times distinct users). At 200 users one ANR is 0.5%, over the ANR
  # limit and a "regression" from 0%, so without it one user halts a ramp.
  # Play rounds the user counts; for a version at 100+ users the estimate for
  # one user stays at 1.5 or under, and for two users above it.
  MIN_AFFECTED = 1.5
  # A step's first full Play day publishes its rates about three days after
  # the step, so 72 hours would alert on a healthy ramp.
  ESCALATE_AFTER = 96 * 60 * 60
  ZONE = "America/Los_Angeles" # Play's DAILY days

  # kind is :pass, :fail (halt the rollout) or :hold (take no step).
  # escalate asks a person to look; a :fail always does.
  Verdict = Struct.new(:kind, :escalate, :reason, keyword_init: true) do
    def pass? = kind == :pass
    def fail? = kind == :fail
  end

  def self.pass(reason) = Verdict.new(kind: :pass, escalate: false, reason: reason)
  def self.fail(reason) = Verdict.new(kind: :fail, escalate: true, reason: reason)
  def self.hold(reason, escalate:) = Verdict.new(kind: :hold, escalate: escalate, reason: reason)

  # What to do when the vitals could not be read at all. Off 1% Play usually
  # has nothing for a version with about 10 users a day, so holding there
  # would stall every release at 1%.
  def self.unavailable(error, step_pct:, last_step: nil, now: nil)
    # Still alert: a broken read must be fixed before the step off 20%.
    if step_pct == 1
      return Verdict.new(kind: :pass, escalate: true,
                         reason: "vitals unavailable (#{error}); the step off 1% rests on the review and new bugs")
    end

    # A broken read will not heal by waiting, so it alerts at once.
    hold("vitals unavailable (#{error})", escalate: true)
  end

  # vitals: the play_vitals_get hash (string keys). Codes are full Play
  # version codes as strings. step_pct is the current step (1, 20 or 50).
  def self.judge(vitals, new_code:, prev_code:, step_pct:, last_step:, now:)
    new_code = new_code.to_s
    prev_code = prev_code.to_s
    fresh = vitals.fetch("freshness")
    rate_end = [fresh.dig("crash", "latest_data_date"), fresh.dig("anr", "latest_data_date")].compact.min
    days = days_after(vitals, last_step)
    rows = (vitals["rows"] || []).to_h { |r| [[r["date"], r["version_code"].to_s], r] }

    rated = days.select { |d| rate_end && d <= rate_end }.filter_map do |d|
      n = rows[[d, new_code]]
      p = rows[[d, prev_code]]
      [d, n, p] if complete?(n) && complete?(p)
    end

    if step_pct == 1
      judge_off_one(vitals, rated, new_code, prev_code, days)
    else
      judge_ramp(vitals, rated, new_code, prev_code, days, step_pct, last_step, now)
    end
  end

  # Off 1% the new version sees about 10 users a day: pool the days, weighting
  # each day's rate by its users, with no floor.
  def self.judge_off_one(vitals, rated, new_code, prev_code, days)
    unless rated.empty?
      n = pool(rated.map { _2 })
      p = pool(rated.map { _3 })
      breaches = breaches(n, p)
      span = "#{rated.size} day(s) pooled, #{rated.first[0]}..#{rated.last[0]}"
      return pass("#{span}: #{describe(n, p)}") if breaches.empty?

      user_days = rated.sum { _2["crash_distinct_users"].to_f }
      # One crash can cross a limit at this size, so a small sample asks a
      # person instead of halting.
      if user_days < MIN_USERS
        return hold("#{span}, only #{user_days.round} user-days: #{breaches.join('; ')}", escalate: true)
      end

      return fail("#{span}: #{breaches.join('; ')}")
    end

    fb = fallback(vitals, new_code, prev_code, 1, days)
    return pass("no rates or usable crash reports for #{new_code} yet; the step off 1% rests on the review and new bugs") if fb.nil?

    fb[:ok] ? pass(fb[:reason]) : hold(fb[:reason], escalate: true)
  end

  # From 20% up each day is judged on its own, with both versions at
  # MIN_USERS or more, and every such day must pass.
  def self.judge_ramp(vitals, rated, new_code, prev_code, days, step_pct, last_step, now)
    floored = rated.select do |_, n, p|
      [n, p].all? { |r| r["crash_distinct_users"].to_f >= MIN_USERS && r["anr_distinct_users"].to_f >= MIN_USERS }
    end
    unless floored.empty?
      failures = floored.flat_map do |d, n, p|
        breaches(n, p, min_affected: MIN_AFFECTED).map { |b| "#{d}: #{b}" }
      end
      return fail(failures.join("; ")) unless failures.empty?

      return pass(floored.map { |d, n, p| "#{d}: #{describe(n, p)}" }.join("; "))
    end

    fb = fallback(vitals, new_code, prev_code, step_pct, days)
    if fb.nil?
      return hold("no day since the last step has rates for both versions with #{MIN_USERS}+ users, " \
                  "and no usable crash reports", escalate: now - last_step >= ESCALATE_AFTER)
    end

    fb[:ok] ? pass(fb[:reason]) : hold(fb[:reason], escalate: true)
  end

  # Play leaves low-traffic versions out of the rates, so the crash and ANR
  # report counts stand in. They are trusted only when they demonstrably
  # include a version the rates left out; then no row for the new version
  # means no reports. Returns nil for no result.
  def self.fallback(vitals, new_code, prev_code, step_pct, days)
    errors = vitals["error_counts"] || []
    fresh = vitals.fetch("freshness")
    err_end = fresh.dig("errors", "latest_data_date")
    rate_end = [fresh.dig("crash", "latest_data_date"), fresh.dig("anr", "latest_data_date")].compact.min
    # From 20% up the new version has the traffic for rates, so the counts
    # only stand in on days Play published rates for and left it out. A day
    # whose rates are still to come is waited for: judging it on counts would
    # pass the step before the rate limits ever saw it.
    last_day = step_pct == 1 ? err_end : [err_end, rate_end].compact.min
    rated = (vitals["rows"] || []).to_set { |r| [r["date"], r["version_code"].to_s] }
    window = days.select { |d| last_day && d <= last_day }
    # A day with rates for the new version below the user floor is a sample
    # too small to judge, not a gap for the counts to fill.
    window = window.reject { |d| rated.include?([d, new_code]) } if step_pct > 1
    return nil if window.empty? || rate_end.nil?

    trusted = errors.any? { |e| e["date"] <= rate_end && !rated.include?([e["date"], e["version_code"].to_s]) }
    return nil unless trusted

    in_window = errors.select { |e| window.include?(e["date"]) }
    new_reports = sum_reports(in_window, new_code)
    prev_reports = sum_reports(in_window, prev_code)
    limit = 2 + (2.0 * step_pct / (100 - step_pct) * prev_reports)
    reported = in_window.select { |e| e["version_code"].to_s == new_code && e["report_count"].to_f.positive? }
    new_issues = reported.map { |e| e["issue_id"] }.uniq.reject do |issue|
      errors.any? do |e|
        e["issue_id"] == issue && e["report_count"].to_f.positive? && e["version_code"].to_i < new_code.to_i
      end
    end

    span = "crash reports #{window.first}..#{window.last}"
    counts = "#{new_code} #{fmt(new_reports)} report(s), limit #{fmt(limit)} from #{prev_code}'s #{fmt(prev_reports)}"
    problems = []
    problems << "too many reports (#{counts})" if new_reports > limit
    problems << "issue(s) seen only on #{new_code}: #{new_issues.join(', ')}" unless new_issues.empty?
    return { ok: true, reason: "#{span}: #{counts}" } if problems.empty?

    { ok: false, reason: "#{span}: #{problems.join('; ')}" }
  end

  # Play days (YYYY-MM-DD) in the data whose start, in Play's timezone, is
  # after the last step.
  def self.days_after(vitals, last_step)
    dates = (vitals["rows"] || []).map { |r| r["date"] } + (vitals["error_counts"] || []).map { |e| e["date"] }
    dates.uniq.sort.select { |d| day_start(d) > last_step }
  end

  def self.day_start(date)
    y, m, d = date.split("-").map { |s| Integer(s, 10) }
    in_zone(ZONE) { Time.local(y, m, d) }.utc
  end

  # Time.local in another zone without a timezone gem. Not thread-safe, which
  # a one-shot script does not need.
  def self.in_zone(zone)
    saved = ENV["TZ"]
    ENV["TZ"] = zone
    yield
  ensure
    saved.nil? ? ENV.delete("TZ") : ENV["TZ"] = saved
  end

  def self.complete?(row)
    row && %w[user_perceived_crash_rate user_perceived_anr_rate crash_distinct_users anr_distinct_users]
      .all? { |k| !row[k].nil? }
  end

  def self.pool(rows)
    {
      "user_perceived_crash_rate" => weighted(rows, "user_perceived_crash_rate", "crash_distinct_users"),
      "user_perceived_anr_rate" => weighted(rows, "user_perceived_anr_rate", "anr_distinct_users")
    }
  end

  def self.weighted(rows, rate, users)
    total = rows.sum { |r| r[users].to_f }
    return 0.0 if total.zero?

    rows.sum { |r| r[rate].to_f * r[users].to_f } / total
  end

  # min_affected: the fewest users on the new version a breach must stand for;
  # n then needs its distinct users. Off 1% the pooled sample is small by
  # design and has its own hold, so it gets no floor.
  def self.breaches(n, p, min_affected: 0)
    [
      ["crash", "user_perceived_crash_rate", "crash_distinct_users", CRASH_LIMIT],
      ["ANR", "user_perceived_anr_rate", "anr_distinct_users", ANR_LIMIT]
    ].filter_map do |name, key, users, limit|
      nv = n[key].to_f
      pv = p[key].to_f
      next if min_affected.positive? && nv * n[users].to_f <= min_affected

      if nv >= limit
        "#{name} #{pct(nv)} is at or over the #{pct(limit)} limit"
      elsif nv >= RATIO * pv && nv >= pv + MARGIN
        "#{name} #{pct(nv)} is a regression from #{pct(pv)}"
      end
    end
  end

  def self.describe(n, p)
    "crash #{pct(n['user_perceived_crash_rate'].to_f)} vs #{pct(p['user_perceived_crash_rate'].to_f)}, " \
      "ANR #{pct(n['user_perceived_anr_rate'].to_f)} vs #{pct(p['user_perceived_anr_rate'].to_f)}"
  end

  def self.sum_reports(errors, code)
    errors.select { |e| e["version_code"].to_s == code }.sum { |e| e["report_count"].to_f }
  end

  def self.pct(value) = format("%.2f%%", value * 100)
  def self.fmt(value) = value.round(2).to_s.sub(/\.0\z/, "")
end
