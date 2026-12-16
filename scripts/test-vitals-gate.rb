#!/usr/bin/env ruby
# frozen_string_literal: true

# Verifies the crash and ANR gate rollout-tick.yml applies before each Blokada
# 6 Play ramp step, and the parsing of the Play Reporting API it reads.
# Free of credentials and of the network, like test-store-rollout.rb.
require "time"
require_relative "vitals_gate"
require_relative "play_vitals"

FAILURES = []

def check(name)
  ok = begin
    yield
  rescue StandardError => e
    puts("     #{e.class}: #{e.message}")
    false
  end
  puts(ok ? "ok   #{name}" : "FAIL #{name}")
  FAILURES << name unless ok
end

NEW = "669001286"
PREV = "669001278"
# 2026-12-11 13:15 UTC is 05:15 in Los Angeles, so Play day 12-12 is the
# first that started after it.
STEP = Time.utc(2026, 12, 11, 13, 15)
NOW = Time.utc(2026, 12, 14, 11, 0)

def row(date, code, crash: 0.0, anr: 0.0, users: 900)
  { "date" => date, "version_code" => code, "crash_distinct_users" => users, "anr_distinct_users" => users,
    "user_perceived_crash_rate" => crash, "user_perceived_anr_rate" => anr }
end

def err(date, code, issue, count)
  { "date" => date, "version_code" => code, "report_type" => "CRASH", "issue_id" => issue, "report_count" => count }
end

def vitals(rows: [], errors: [], rates_to: "2026-12-12", errors_to: "2026-12-13")
  { "freshness" => { "crash" => { "latest_data_date" => rates_to }, "anr" => { "latest_data_date" => rates_to },
                     "errors" => { "latest_data_date" => errors_to } },
    "rows" => rows, "error_counts" => errors }
end

def judge(v, step:, now: NOW)
  VitalsGate.judge(v, new_code: NEW, prev_code: PREV, step_pct: step, last_step: STEP, now: now)
end

check("a Play day starts at midnight in Los Angeles") do
  VitalsGate.day_start("2026-12-12") == Time.utc(2026, 12, 12, 8) &&
    VitalsGate.day_start("2026-07-01") == Time.utc(2026, 7, 1, 7)
end

check("only days that started after the last step count") do
  v = vitals(rows: [row("2026-12-11", NEW, crash: 0.5, users: 900), row("2026-12-11", PREV)])
  judge(v, step: 20).kind == :hold
end

# From 20% up: each day alone, 100+ users per version.
check("20%: a clean day with 100 users each passes (build 1286 on 2026-12-12)") do
  v = vitals(rows: [row("2026-12-12", NEW, users: 100), row("2026-12-12", PREV, crash: 0.0, users: 800)])
  judge(v, step: 20).pass?
end

check("20%: crash at the limit fails") do
  v = vitals(rows: [row("2026-12-12", NEW, crash: 0.0109, users: 200), row("2026-12-12", PREV, users: 800)])
  r = judge(v, step: 20)
  r.fail? && r.escalate && r.reason.include?("limit")
end

check("20%: ANR exactly twice the previous and 0.2 points up fails") do
  v = vitals(rows: [row("2026-12-12", NEW, anr: 0.004, users: 800), row("2026-12-12", PREV, anr: 0.002, users: 800)])
  judge(v, step: 20).fail?
end

check("20%: one user's ANR does not halt (build 1286 on 2026-12-14)") do
  v = vitals(rows: [row("2026-12-12", NEW, anr: 0.0041, users: 200), row("2026-12-12", PREV, anr: 0.0, users: 700)])
  judge(v, step: 50).pass?
end

check("20%: one user over the ANR limit does not halt") do
  v = vitals(rows: [row("2026-12-12", NEW, anr: 0.005, users: 200), row("2026-12-12", PREV, users: 800)])
  judge(v, step: 20).pass?
end

check("20%: two users over the ANR limit halt") do
  v = vitals(rows: [row("2026-12-12", NEW, anr: 0.008, users: 200), row("2026-12-12", PREV, users: 800)])
  judge(v, step: 20).fail?
end

check("1%: the pooled sample has no one-user floor") do
  v = vitals(rows: [row("2026-12-12", NEW, crash: 0.008, users: 150), row("2026-12-12", PREV)])
  judge(v, step: 1).fail?
end

check("20%: twice the previous but under 0.2 points up passes") do
  v = vitals(rows: [row("2026-12-12", NEW, anr: 0.002, users: 200), row("2026-12-12", PREV, anr: 0.001, users: 800)])
  judge(v, step: 20).pass?
end

check("20%: every day must pass") do
  v = vitals(rates_to: "2026-12-13",
             rows: [row("2026-12-12", NEW, users: 200), row("2026-12-12", PREV),
                    row("2026-12-13", NEW, crash: 0.02, users: 200), row("2026-12-13", PREV)])
  judge(v, step: 20).fail?
end

check("20%: a day under 100 users does not count, and with no fallback the step holds quietly") do
  v = vitals(rows: [row("2026-12-12", NEW, crash: 0.5, users: 40), row("2026-12-12", PREV)])
  r = judge(v, step: 20, now: STEP + (24 * 3600))
  r.kind == :hold && !r.escalate
end

check("20%: still holding 96 hours after the step escalates") do
  r = judge(vitals, step: 20, now: STEP + (95 * 3600))
  next false if r.escalate

  r = judge(vitals, step: 20, now: STEP + (96 * 3600))
  r.kind == :hold && r.escalate
end

# Off 1%: pooled, no floor.
check("1%: no rates and no usable reports pass") do
  r = judge(vitals, step: 1)
  r.pass? && !r.escalate
end

check("1%: pooled rates weight each day by its users") do
  v = vitals(rates_to: "2026-12-13",
             rows: [row("2026-12-12", NEW, crash: 0.02, users: 10), row("2026-12-12", PREV, crash: 0.001),
                    row("2026-12-13", NEW, crash: 0.0, users: 190), row("2026-12-13", PREV, crash: 0.001)])
  judge(v, step: 1).pass? # 0.02 * 10 / 200 = 0.001
end

check("1%: a breach under 100 user-days holds and escalates instead of halting") do
  v = vitals(rows: [row("2026-12-12", NEW, crash: 0.1, users: 10), row("2026-12-12", PREV)])
  r = judge(v, step: 1)
  r.kind == :hold && r.escalate
end

check("1%: a breach over 100 user-days halts") do
  v = vitals(rows: [row("2026-12-12", NEW, crash: 0.1, users: 150), row("2026-12-12", PREV)])
  judge(v, step: 1).fail?
end

# The report fallback, trusted only when it shows a version the rates left out.
OLD_ONLY = err("2026-12-10", "669001219", "old", 1) # 1219 has no rates row: proves the counts are not cut off

check("fallback: counts within the limit and known issues pass") do
  v = vitals(errors: [OLD_ONLY, err("2026-12-12", NEW, "known", 3), err("2026-12-12", PREV, "known", 40)])
  r = judge(v, step: 20)
  r.pass? && r.reason.include?("crash reports") # limit 2 + 2*20/80*40 = 22
end

check("fallback: from 20% up, a day with the new version's rates under the floor is not judged on counts") do
  # 1278 has no rates row on 12-12, so the counts are trusted; 1286 has 40 users.
  v = vitals(rows: [row("2026-12-12", NEW, users: 40)],
             errors: [OLD_ONLY, err("2026-12-12", NEW, "known", 1), err("2026-12-12", PREV, "known", 40)])
  r = judge(v, step: 20)
  r.kind == :hold && !r.reason.include?("limit")
end

check("fallback: an issue seen only on the new version holds and escalates") do
  v = vitals(errors: [OLD_ONLY, err("2026-12-12", NEW, "fresh", 1), err("2026-12-12", PREV, "known", 40)])
  r = judge(v, step: 20)
  r.kind == :hold && r.escalate && r.reason.include?("fresh")
end

check("fallback: an issue counts as known only with reports on an older version") do
  v = vitals(errors: [OLD_ONLY, err("2026-12-12", NEW, "x", 1), err("2026-12-12", PREV, "x", 0)])
  judge(v, step: 20).kind == :hold
end

check("fallback: too many reports holds") do
  # The issue is known from before the step, so only the count can hold it.
  v = vitals(errors: [OLD_ONLY, err("2026-12-10", PREV, "known", 5), err("2026-12-12", NEW, "known", 3)])
  r = judge(v, step: 1)
  r.kind == :hold && r.reason.include?("too many") # limit 2 + 2*1/99*0 = 2
end

check("fallback: the limit grows with the previous version's reports") do
  v = vitals(errors: [OLD_ONLY, err("2026-12-12", NEW, "known", 3), err("2026-12-12", PREV, "known", 50)])
  judge(v, step: 1).pass? # limit 2 + 2*1/99*50 = 3.01
end

check("fallback: untrusted when every reported version has rates") do
  v = vitals(rows: [row("2026-12-10", "669001219")],
             errors: [OLD_ONLY, err("2026-12-13", NEW, "fresh", 9)])
  judge(v, step: 1).pass? # no result off 1% is a pass
end

check("fallback: from 20% up, a day whose rates are not out yet is waited for, not judged on counts") do
  # Errors run a day ahead of rates: 12-13 has counts but no rates yet.
  v = vitals(errors: [OLD_ONLY, err("2026-12-13", NEW, "known", 1), err("2026-12-13", PREV, "known", 40)])
  r = judge(v, step: 20)
  r.kind == :hold && !r.escalate
end

check("fallback: off 1% the counts may run ahead of the rates") do
  v = vitals(errors: [OLD_ONLY, err("2026-12-13", NEW, "fresh", 1), err("2026-12-12", PREV, "known", 40)])
  judge(v, step: 1).kind == :hold # the new issue on 12-13 is seen
end

check("fallback: reports before the last step are ignored") do
  v = vitals(errors: [OLD_ONLY, err("2026-12-11", NEW, "fresh", 9)])
  judge(v, step: 1).pass?
end

check("unavailable vitals pass off 1% but alert") do
  r = VitalsGate.unavailable("HTTP 403", step_pct: 1, last_step: STEP, now: NOW)
  r.pass? && r.escalate
end

check("unavailable vitals hold from 20% up and alert at once") do
  r = VitalsGate.unavailable("HTTP 403", step_pct: 20, last_step: STEP, now: STEP + 3600)
  r.kind == :hold && r.escalate
end

# PlayVitals parsing, with a fake API.
def la(y, m, d, **extra) = { "year" => y, "month" => m, "day" => d, "timeZone" => { "id" => "America/Los_Angeles" } }.merge(extra)

def fresh(end_time) = { "freshnessInfo" => { "freshnesses" => [
  { "aggregationPeriod" => "HOURLY", "latestEndTime" => la(2026, 12, 14, "hours" => 5) },
  { "aggregationPeriod" => "DAILY", "latestEndTime" => end_time }
] } }

def metric(name, value) = { "metric" => name, "decimalValue" => (value.nil? ? nil : { "value" => value }) }.compact

def fake_api(pages)
  calls = []
  api = lambda do |method, path, body|
    calls << [method, path, body && body.dup]
    if method == :get
      path.end_with?("errorCountMetricSet") ? fresh(la(2026, 12, 14, "hours" => 1)) : fresh(la(2026, 12, 13))
    else
      set = path[%r{/(\w+):query}, 1]
      queue = pages.fetch(set)
      queue.shift || { "rows" => [] }
    end
  end
  [api, calls]
end

def rate_row(day, code, users, rate, perceived, rate_name, percv_name)
  { "startTime" => la(2026, 12, day), "dimensions" => [{ "dimension" => "versionCode", "stringValue" => code }],
    "metrics" => [metric("distinctUsers", users), metric(rate_name, rate), metric(percv_name, perceived)] }
end

check("parses rates, merges crash and ANR, floors a mid-day freshness") do
  api, calls = fake_api(
    "crashRateMetricSet" => [{ "rows" => [rate_row(12, NEW, "100", "0.0259", "", "crashRate", "userPerceivedCrashRate")],
                               "nextPageToken" => "p2" },
                             { "rows" => [rate_row(12, PREV, "800", "0.0117", "0", "crashRate", "userPerceivedCrashRate")] }],
    "anrRateMetricSet" => [{ "rows" => [rate_row(12, NEW, "100", "0", nil, "anrRate", "userPerceivedAnrRate")] }],
    "errorCountMetricSet" => [{ "rows" => [
      { "startTime" => la(2026, 12, 13), "dimensions" => [{ "dimension" => "reportType", "stringValue" => "CRASH" },
                                                          { "dimension" => "versionCode", "int64Value" => NEW },
                                                          { "dimension" => "issueId", "stringValue" => "a" }],
        "metrics" => [metric("errorReportCount", "1"), metric("distinctUsers", "1")] },
      { "startTime" => la(2026, 12, 13), "dimensions" => [{ "dimension" => "reportType", "stringValue" => "NON_FATAL" },
                                                          { "dimension" => "versionCode", "int64Value" => NEW },
                                                          { "dimension" => "issueId", "stringValue" => "b" }],
        "metrics" => [metric("errorReportCount", "5")] }
    ] }]
  )
  v = PlayVitals.fetch("org.blokada.sex", days: 14, call: api)
  n = v["rows"].find { |r| r["version_code"] == NEW }
  second_page = calls.find { |_, path, body| path.include?("crashRate") && body && body["pageToken"] == "p2" }
  v.dig("freshness", "crash", "latest_data_date") == "2026-12-12" &&
    v.dig("freshness", "errors", "latest_data_date") == "2026-12-13" &&
    n["crash_rate"] == 0.0259 && n["user_perceived_crash_rate"] == 0.0 && n["user_perceived_anr_rate"].nil? &&
    n["anr_distinct_users"] == 100.0 && v["rows"].size == 2 && !second_page.nil? &&
    v["error_counts"].map { |e| e["issue_id"] } == ["a"]
end

check("a row that is not at midnight is refused") do
  api, = fake_api("crashRateMetricSet" => [{ "rows" => [{ "startTime" => la(2026, 12, 12, "hours" => 3),
                                                          "dimensions" => [{ "dimension" => "versionCode", "stringValue" => NEW }],
                                                          "metrics" => [] }] }],
                  "anrRateMetricSet" => [], "errorCountMetricSet" => [])
  begin
    PlayVitals.fetch("org.blokada.sex", days: 14, call: api)
    false
  rescue PlayVitals::Error => e
    e.message.include?("not midnight")
  end
end

check("another timezone is refused") do
  PlayVitals.date({ "year" => 2026, "month" => 12, "day" => 1, "timeZone" => { "id" => "UTC" } }, midnight: true)
  false
rescue PlayVitals::Error
  true
end

check("a bad decimal is refused") do
  PlayVitals.decimal(metric("crashRate", "NaN"))
  false
rescue PlayVitals::Error
  true
end

if FAILURES.empty?
  puts("PASS: vitals gate")
else
  puts("FAIL: #{FAILURES.size} vitals gate case(s)")
  exit(1)
end
