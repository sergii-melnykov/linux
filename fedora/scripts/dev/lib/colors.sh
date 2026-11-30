#!/bin/bash
# Minimal log helpers for host dev scripts.

info() { echo "ℹ️  $*"; }
success() { echo "✅ $*"; }
warn() { echo "⚠️  $*"; }
error() { echo "❌ $*" >&2; }