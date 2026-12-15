#!/usr/bin/env ruby
# frozen_string_literal: true

# Decides release day for release-day.yml: keep this week's candidate, or pick
# the newest build with a fully green CI Release run (scripts/release_pick.rb).
# Reads only, through `gh api`; the workflow creates the milestone and
# dispatches the device review and the Android smoke.
#
# Writes to --output (GITHUB_OUTPUT): action=keep|pick|none, build, version.
# Writes the report to --report. Fails closed: an error exits non-zero, and the
# workflow alerts on it.

require "json"
require "open3"
require "optparse"
require_relative "release_pick"

APP = "blokadaorg/blokada"
TRACKER = "blokadaorg/issue-tracker"

options = {}
OptionParser.new do |opts|
  opts.on("--output FILE", "where to append key=value results") { |v| options[:output] = v }
  opts.on("--report FILE", "where to write the Markdown report") { |v| options[:report] = v }
end.parse!
abort("--output and --report are required") unless options.values_at(:output, :report).all?

# The tracker is private and read with the blokada-ci App's token
# (TRACKER_TOKEN); the app repo with the workflow's own (GH_TOKEN).
def gh(path, paginate: false)
  env = path.start_with?("repos/#{TRACKER}/") && ENV["TRACKER_TOKEN"] ? { "GH_TOKEN" => ENV["TRACKER_TOKEN"] } : {}
  args = ["gh", "api", path]
  # --slurp joins the pages into one array of pages.
  args += ["--paginate", "--slurp"] if paginate
  out, err, status = Open3.capture3(env, *args)
  raise "gh api #{path} failed: #{err.strip}" unless status.success?

  data = JSON.parse(out)
  paginate ? data.flatten(1) : data
end

def finish(options, action:, lines:, build: nil, version: nil)
  File.write(options[:report], lines.map { |l| "#{l}\n" }.join)
  File.open(options[:output], "a") do |f|
    f.puts("action=#{action}")
    f.puts("build=#{build}")
    f.puts("version=#{version}")
  end
  puts(lines)
  exit(0)
end

record_tags = gh("repos/#{APP}/git/matching-refs/tags/2", paginate: true)
              .map { |r| r["ref"].delete_prefix("refs/tags/") }
              .grep(ReleasePick::VERSION)
milestones = gh("repos/#{TRACKER}/milestones?state=open&per_page=100", paginate: true)

candidate = ReleasePick.candidate(milestones, record_tags)
if candidate
  build = candidate["title"][ReleasePick::VERSION, 1]
  finish(options, action: "keep", build: build, version: candidate["title"],
                  lines: ["This week's candidate is #{candidate["title"]} (build #{build}, milestone ##{candidate["number"]}); kept."])
end

last = ReleasePick.last_released(record_tags)
builds = gh("repos/#{APP}/git/matching-refs/tags/build/", paginate: true).filter_map do |r|
  n = r["ref"][%r{\Arefs/tags/build/(\d+)\z}, 1]&.to_i
  next if n.nil? || n <= last

  # Build tags are annotated: the tag object holds the version and the commit.
  raise "build/#{n} is not an annotated tag" unless r.dig("object", "type") == "tag"

  tag = gh("repos/#{APP}/git/tags/#{r.dig("object", "sha")}")
  { "n" => n, "sha" => tag.dig("object", "sha"), "version" => tag["message"].to_s.lines.first.to_s.strip }
end

run_for = lambda do |b|
  runs = gh("repos/#{APP}/actions/workflows/ci-release.yml/runs?head_sha=#{b["sha"]}&per_page=20")["workflow_runs"]
  run = runs.select { |r| r["head_branch"] == "main" }.max_by { |r| r["created_at"] }
  next nil if run.nil?

  run.merge("jobs" => gh("repos/#{APP}/actions/runs/#{run["id"]}/jobs?filter=latest&per_page=50")["jobs"])
end

picked = ReleasePick.pick(builds, last_released: last, run_for: run_for)
lines = picked["skipped"].map { |s| "- Skipped #{s}" }
if picked["build"].nil?
  finish(options, action: "none",
                  lines: ["No build newer than the last release (build #{last}) has a fully green CI Release run; nothing picked."] + lines)
end
finish(options, action: "pick", build: picked["build"], version: picked["version"],
                lines: ["Picked #{picked["version"]} (build #{picked["build"]}, `#{picked["sha"][0, 8]}`), the newest build with a fully green CI Release run since the last release (build #{last})."] + lines)
