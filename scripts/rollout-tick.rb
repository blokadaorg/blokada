#!/usr/bin/env ruby
# frozen_string_literal: true

# Decides the day's Blokada 6 Play ramp action for rollout-tick.yml: advance,
# halt or nothing, with the evidence. Reads only: the workflow then dispatches
# store-rollout.yml, which enforces the ladder, the go-live and the 24 hours
# again before it writes anything.
#
# Writes to --output (GITHUB_OUTPUT): android=advance|halt|halted|none, alert=true
# when a person must look, and build. Writes the report to --report.
# Fails closed: an error exits non-zero, and the workflow alerts on it.

require "optparse"
require_relative "play_rollout"
require_relative "rollout_policy"
require_relative "vitals_gate"
require_relative "play_vitals"

PACKAGE = "org.blokada.sex"
TRACK = "production"

options = { days: 14 }
OptionParser.new do |opts|
  opts.on("--json-key KEY", "Play service account JSON") { |v| options[:json_key] = v }
  opts.on("--output FILE", "where to append key=value results") { |v| options[:output] = v }
  opts.on("--report FILE", "where to write the Markdown report") { |v| options[:report] = v }
end.parse!
abort("--json-key, --output and --report are required") unless options.values_at(:json_key, :output, :report).all?

def finish(options, android:, alert:, lines:, build: nil)
  File.write(options[:report], lines.map { |l| "#{l}\n" }.join)
  File.open(options[:output], "a") do |f|
    f.puts("android=#{android}")
    f.puts("alert=#{alert}")
    f.puts("build=#{build}")
  end
  puts(lines)
  exit(0)
end

# Read the production track without changing it.
begin
  pinned = ENV["PLAY_ROLLOUT_FASTLANE_VERSION"].to_s
  gem("fastlane", pinned) unless pinned.empty?
  require "supply"
  Supply.config = FastlaneCore::Configuration.create(
    Supply::Options.available_options, { json_key: options[:json_key], package_name: PACKAGE }
  )
  client = Supply::Client.make_from_config(params: Supply.config)
  client.begin_edit(package_name: PACKAGE)
  begin
    releases = client.tracks(TRACK).first&.releases || []
  ensure
    client.abort_current_edit
  end
end

now = Time.now.utc
staged = releases.find { |r| r.status == PlayRollout::IN_PROGRESS } ||
         releases.find { |r| r.status == PlayRollout::HALTED }
if staged.nil?
  finish(options, android: "none", alert: false, lines: ["Blokada 6 Android: no staged rollout on #{TRACK}; nothing to ramp."])
end
build = RolloutPolicy.play_build(staged)
where = "Blokada 6 Android build #{build}, #{PlayRollout.describe([staged])}"
if staged.status == PlayRollout::HALTED
  # Halting already alerted; resuming is a maintainer's call. iOS waits too.
  finish(options, android: "halted", alert: false, build: build, lines: ["#{where}: halted, waiting for a maintainer."])
end

begin
  last = RolloutPolicy.last_step(staged, tags: RolloutPolicy::GitTags.new)
rescue RolloutPolicy::ByHand => e
  # A raise off the ladder: the rest of this ramp is by hand.
  finish(options, android: "none", alert: false, build: build, lines: ["#{where}: ramped by hand (#{e.message})."])
rescue RolloutPolicy::Refusal => e
  # A missing go-live or ramp record stalls the ramp until someone looks.
  finish(options, android: "none", alert: true, build: build, lines: ["#{where}: cannot ramp (#{e.message})."])
end

previous = releases.find { |r| r.status == PlayRollout::COMPLETED }&.version_codes&.first
step_pct = RolloutPolicy.percent(staged.user_fraction)
new_code = staged.version_codes.first.to_s
verdict =
  if previous.nil?
    VitalsGate.hold("no completed release on #{TRACK} to compare with", escalate: true)
  else
    # Only reading the vitals may fail into the unavailable rule; a bug in the
    # gate itself must fail the run, never pass a step.
    vitals = begin
      PlayVitals.fetch(PACKAGE, days: options[:days], call: PlayVitals.http(options[:json_key]))
    rescue StandardError => e
      e
    end
    if vitals.is_a?(Exception)
      VitalsGate.unavailable(vitals.message, step_pct: step_pct, last_step: last, now: now)
    else
      VitalsGate.judge(vitals, new_code: new_code, prev_code: previous, step_pct: step_pct, last_step: last, now: now)
    end
  end

due_at = last + RolloutPolicy::MIN_STEP_SECONDS
android =
  if verdict.fail? then "halt"
  elsif verdict.pass? && now >= due_at then "advance"
  else "none"
  end

lines = [
  "#{where}, step since #{last.iso8601}, compared with #{previous || 'nothing'}.",
  "Vitals gate: #{verdict.kind} — #{verdict.reason}",
  case android
  when "halt" then "Action: halt the rollout."
  when "advance" then "Action: advance to #{RolloutPolicy.percent(RolloutPolicy.next_fraction(staged.user_fraction))}%."
  else
    verdict.pass? ? "Action: none, the next step is due at #{due_at.iso8601}." : "Action: none, holding the step."
  end
]
finish(options, android: android, alert: verdict.escalate, build: build, lines: lines)
