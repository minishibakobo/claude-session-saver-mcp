#!/bin/bash
cd "$(dirname "$0")/.."
if [ ! -x .picoruby/bin/ruby ]; then
  echo "ERROR: PicoRuby is not built. Run: rake runtime" >&2
  exit 1
fi
exec .picoruby/bin/ruby -rbundler/setup scripts/mcp_server.rb
