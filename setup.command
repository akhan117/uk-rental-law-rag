#!/bin/bash
# Double-click this to switch between Fast and Private mode: it asks the
# question again, checks the install, then starts the app. Everything else
# (including the first-time setup) happens in start.command.
exec bash "$(dirname "$0")/start.command" --setup
