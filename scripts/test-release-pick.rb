#!/usr/bin/env ruby
# frozen_string_literal: true

# Verifies the release-day rules release-day.yml applies: which build gets
# picked and when an earlier pick is kept. Free of credentials and of the
# network, like test-vitals-gate.rb.
require_relative "release_pick"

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

JOBS = %w[allocate translation_coverage ios\ (six) ios\ (family) android\ (six) android\ (family)]
       .map { |n| { "name" => n, "conclusion" => "success" } }
GREEN = { "status" => "completed", "conclusion" => "success", "jobs" => JOBS }.freeze

def build(n, sha: "sha#{n}", version: "26.12.#{n}")
  { "n" => n, "sha" => sha, "version" => version }
end

def pick(builds, runs, last: 1286)
  asked = []
  result = ReleasePick.pick(builds, last_released: last, run_for: lambda { |b|
    asked << b["n"]
    runs[b["n"]]
  })
  [result, asked]
end

check("keeps an open release milestone that has no record tag") do
  ms = [{ "number" => 3, "title" => "Family Android MVP" }, { "number" => 8, "title" => "26.12.1286" },
        { "number" => 9, "title" => "26.12.1303" }]
  ReleasePick.candidate(ms, ["26.12.1278", "26.12.1286"])["number"] == 9
end

check("released milestones that are still open are not a candidate") do
  ms = [{ "number" => 7, "title" => "26.12.1278" }, { "number" => 8, "title" => "26.12.1286" }]
  ReleasePick.candidate(ms, ["26.12.1278", "26.12.1286"]).nil?
end

check("two unreleased release milestones are an error, not a guess") do
  ms = [{ "number" => 9, "title" => "26.12.1303" }, { "number" => 10, "title" => "26.12.1305" }]
  ReleasePick.candidate(ms, [])
  false
rescue ReleasePick::Error
  true
end

check("last release is the highest record tag build") do
  ReleasePick.last_released(["26.11.1271", "26.12.1286", "26.12.1278"]) == 1286 && ReleasePick.last_released([]).zero?
end

check("picks the newest green build and stops asking") do
  r, asked = pick([build(1290), build(1303), build(1301)], { 1303 => GREEN, 1301 => GREEN, 1290 => GREEN })
  r["build"] == 1303 && asked == [1303]
end

check("skips a failed, cancelled or running build for the next green one") do
  runs = {
    1305 => { "status" => "in_progress", "conclusion" => nil },
    1304 => { "status" => "completed", "conclusion" => "failure", "jobs" => JOBS },
    1303 => { "status" => "completed", "conclusion" => "cancelled", "jobs" => JOBS },
    1301 => GREEN
  }
  r, = pick([1305, 1304, 1303, 1301].map { |n| build(n) }, runs)
  r["build"] == 1301 && r["skipped"].size == 3 && r["skipped"][0].include?("in_progress")
end

check("a green run with a skipped job is not shippable") do
  jobs = JOBS.map(&:dup)
  jobs[2]["conclusion"] = "skipped"
  r, = pick([build(1303), build(1301)], { 1303 => GREEN.merge("jobs" => jobs), 1301 => GREEN })
  r["build"] == 1301 && r["skipped"].first.include?("ios (six) skipped")
end

check("a build without a CI Release run is skipped") do
  r, = pick([build(1303)], {})
  r["build"].nil? && r["skipped"] == ["1303: no CI Release run"]
end

check("the older of two tags on one commit is an orphan") do
  r, asked = pick([build(1302, sha: "x"), build(1303, sha: "x")], { 1303 => { "status" => "completed", "conclusion" => "failure", "jobs" => JOBS } })
  r["build"].nil? && asked == [1303] && r["skipped"].last.include?("orphan")
end

check("never picks the released build or older") do
  r, asked = pick([build(1286), build(1280)], { 1286 => GREEN, 1280 => GREEN })
  r["build"].nil? && asked.empty?
end

check("a tag naming another build's version is skipped") do
  r, = pick([build(1303, version: "26.12.1302"), build(1301)], { 1303 => GREEN, 1301 => GREEN })
  r["build"] == 1301 && r["skipped"].first.include?("26.12.1302")
end

puts
if FAILURES.empty?
  puts("All release-day checks passed.")
else
  puts("#{FAILURES.size} failed: #{FAILURES.join("; ")}")
  exit(1)
end
