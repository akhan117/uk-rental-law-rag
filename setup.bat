@echo off
rem Double-click this to switch between Fast and Private mode: it asks the
rem question again, checks the install, then starts the app. Everything else
rem (including the first-time setup) happens in start.bat.
"%~dp0start.bat" --setup
