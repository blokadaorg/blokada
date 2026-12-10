#!/usr/bin/env ruby
# frozen_string_literal: true

# Verifies which version codes verify-play-version-code.rb lets through,
# without credentials or the fastlane runtime.
require_relative "play_version_code"

FAILURES = []

def check(name, actual, expected)
  ok = actual == expected
  puts(ok ? "ok   #{name}" : "FAIL #{name}: got #{actual.inspect}, want #{expected.inspect}")
  FAILURES << name unless ok
end

check("a listed code is released",
      PlayVersionCode.verdict([669_001_290, 669_001_291], 669_001_291), :listed)
check("a code below the newest listed one may be superseded on its track",
      PlayVersionCode.verdict([669_001_291], 669_001_286), :maybe_superseded)
check("a code above every listed one was never uploaded",
      PlayVersionCode.verdict([669_001_291], 669_001_292), :never_uploaded)
check("nothing listed means nothing was uploaded",
      PlayVersionCode.verdict([], 669_001_286), :never_uploaded)

abort("#{FAILURES.size} failed") unless FAILURES.empty?
