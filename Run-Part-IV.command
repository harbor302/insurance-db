#!/bin/zsh
set -eu
cd "$(dirname "$0")"
if [[ ! -x .venv/bin/python ]]; then
  echo "Set up Python using README.md first."
  exit 1
fi
echo "Open http://127.0.0.1:5084/ in a browser. Press Control-C to stop."
exec .venv/bin/python -B part4/app.py
