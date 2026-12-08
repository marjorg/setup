#!/usr/bin/env python3
"""Claude usage for today, the last 7 days, and all time, as one JSON object,
with each period's tokens over time: today by hour, the week by day, and all
time by week.

The Claude record omarchy-agent-usage-update writes only breaks today and all
time down, so this reads the same rows its Claude collector counts (Claude
Code transcripts through the shared index, plus pi and opencode sessions on
the anthropic provider) with that collector's own readers and filters, and
totals them per period. Nothing here touches the network.
"""

from __future__ import annotations

import json
import math
import os
import sys
from datetime import date, datetime, timedelta
from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader
from pathlib import Path

sys.dont_write_bytecode = True


def load_collector():
  omarchy = Path(os.environ.get("OMARCHY_PATH") or "/usr/share/omarchy")
  sys.path.insert(0, str(omarchy / "shell" / "plugins" / "agents"))
  path = omarchy / "bin" / "omarchy-agent-usage-claude"
  loader = SourceFileLoader("omarchy_agent_usage_claude", str(path))
  module = module_from_spec(spec_from_loader(loader.name, loader))
  loader.exec_module(module)
  return module


class Period:
  """Totals of the rows whose day falls in `days` (every row when None),
  counted the way the collector's Stats.add and add_prompts count them."""

  def __init__(self, days: set[str] | None) -> None:
    self.days = days
    self.prompts = 0
    self.sessions: set[str] = set()
    self.active: set[str] = set()
    self.tokens = 0
    self.models: dict[str, dict[str, int]] = {}

  def add(self, row, model: str) -> None:
    if self.days is not None and row.day not in self.days:
      return
    # A tokenless row still books its prompts and says its session was in use.
    total = row.input_tokens + row.output_tokens + row.cache_read + row.cache_write
    self.prompts += row.prompts
    if row.session is not None:
      self.sessions.add(row.session)
    if row.day is not None:
      self.active.add(row.day)
    if total > 0:
      self.tokens += total
      bucket = self.models.setdefault(model, {"inputTokens": 0, "outputTokens": 0, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0})
      bucket["inputTokens"] += row.input_tokens
      bucket["outputTokens"] += row.output_tokens
      bucket["cacheReadInputTokens"] += row.cache_read
      bucket["cacheCreationInputTokens"] += row.cache_write

  def snapshot(self) -> dict:
    return {
      "prompts": self.prompts,
      "sessions": len(self.sessions),
      "activeDays": len(self.active),
      "tokens": self.tokens,
      "modelUsage": self.models,
    }


# The index layout the hourly series reads, as read_claude_code_transcript()
# documents it: records are [key, model, day, input, output, cacheRead,
# cacheWrite, session, messageId, sidechain, moment]. Another version may lay
# them out differently, so the hourly series is left out rather than misread.
KNOWN_INDEX_VERSION = 12
MAX_WEEKS = 26


class Series:
  """Tokens per bucket, and per model within each, in bucket order."""

  def __init__(self, keys: list[str]) -> None:
    self.buckets = {key: {"start": key, "tokens": 0, "models": {}} for key in keys}

  def add(self, key: str | None, model: str, tokens: int) -> None:
    bucket = self.buckets.get(key)
    if bucket is None or tokens <= 0:
      return
    bucket["tokens"] += tokens
    bucket["models"][model] = bucket["models"].get(model, 0) + tokens

  def snapshot(self) -> list[dict]:
    return list(self.buckets.values())


def week_start(day: str) -> str | None:
  try:
    value = date.fromisoformat(day)
  except (TypeError, ValueError):
    return None
  return (value - timedelta(days=value.weekday())).isoformat()


def weekly_keys(labelled: list, today: date) -> list[str]:
  """Every week from the first with usage to this one, the last MAX_WEEKS of them."""
  current = date.fromisoformat(week_start(today.isoformat()))
  starts = [week_start(row.day) for row, _ in labelled if row.day]
  first = min((date.fromisoformat(start) for start in starts if start), default=current)
  first = max(first, current - timedelta(weeks=MAX_WEEKS - 1))
  keys = []
  while first <= current:
    keys.append(first.isoformat())
    first += timedelta(weeks=1)
  return keys


def hourly_today(collectors, claude, index_file: Path | None, base_url: str, today: str) -> list[dict] | None:
  """Today's Claude Code tokens by local hour, from the reply times the shared
  index keeps, deduplicated the way claude_code_usage() does it: one record
  per key (the highest output count), a sidechain's whole copy of its
  parent's reply left out, and each reply placed at its first written copy.
  The cost-state top-ups and pi and opencode replies carry no hour, so the
  hours can add up to a little less than today's total."""
  if index_file is None or getattr(collectors, "CLAUDE_CODE_INDEX_VERSION", None) != KNOWN_INDEX_VERSION:
    return None
  # The loader hands back the files table, or {} for an index of another version or time zone.
  files = collectors._claude_code_load_index(index_file)
  if not isinstance(files, dict) or not files:
    return None

  seen: dict = {}
  earliest: dict = {}
  for entry in files.values():
    for record in (entry.get("records") if isinstance(entry, dict) else None) or []:
      if not isinstance(record, list) or len(record) != 11:
        return None
      if isinstance(record[10], (int, float)) and record[10] < earliest.get(record[0], math.inf):
        earliest[record[0]] = record[10]
      held = seen.get(record[0])
      if held is not None and record[4] < held[4]:
        continue
      seen[record[0]] = record

  parents = {(r[8], r[7], *r[3:7]) for r in seen.values() if r[8] and not r[9]}
  owners: dict = {}
  series = Series([f"{today}T{hour:02d}:00" for hour in range(24)])
  for record in seen.values():
    key, model, day, input_tokens, output_tokens, cache_read, cache_write, session, message_id, sidechain, _ = record
    if day != today or (sidechain and (message_id, session, input_tokens, output_tokens, cache_read, cache_write) in parents):
      continue
    if model not in owners:
      owners[model] = collectors.claude_code_owner(model, base_url)
    moment = earliest.get(key)
    if owners[model] != claude.AGENT_ID or moment is None:
      continue
    hour = datetime.fromtimestamp(moment).hour
    series.add(f"{today}T{hour:02d}:00", model, input_tokens + output_tokens + cache_read + cache_write)
  return series.snapshot()


def main() -> int:
  claude = load_collector()
  claude_dir = claude.config_dir()
  projects = claude_dir / "projects"
  try:
    index_file = claude.claude_code_index_path(projects)
  except Exception:
    index_file = None

  base_url = claude.claude_code_base_url(claude_dir)
  rows, _ = claude.claude_code_usage(claude.AGENT_ID, projects, index_file, base_url)
  pi_rows, _ = claude.scan_pi_sessions(claude.PI_PATTERN, claude.billed_here)
  db_rows, _ = claude.scan_opencode(['anthropic"'], claude.billed_here)

  today = datetime.now().date()
  day = lambda offset: (today - timedelta(days=offset)).isoformat()
  periods = {
    "today": Period({day(0)}),
    "week": Period({day(n) for n in range(7)}),
    "all": Period(None),
  }

  labelled = [(row, row.model) for row in rows]
  labelled += [(row, row.model or "claude") for row in pi_rows]
  labelled += [(row, claude.opencode_model(row.model)) for row in db_rows]
  daily = Series([day(n) for n in range(6, -1, -1)])
  weekly = Series(weekly_keys(labelled, today))
  for row, model in labelled:
    for period in periods.values():
      period.add(row, model)
    tokens = row.input_tokens + row.output_tokens + row.cache_read + row.cache_write
    daily.add(row.day, model, tokens)
    weekly.add(week_start(row.day), model, tokens)

  import collectors
  try:
    hourly = hourly_today(collectors, claude, index_file, base_url, today.isoformat())
  except Exception as exc:
    print(f"stats.py: hourly series unavailable ({exc})", file=sys.stderr)
    hourly = None

  out = {"schemaVersion": 1, "day": today.isoformat(), "updatedAt": datetime.now().astimezone().isoformat()}
  out.update({name: period.snapshot() for name, period in periods.items()})
  out["series"] = {"today": hourly, "week": daily.snapshot(), "all": weekly.snapshot()}
  json.dump(out, sys.stdout, separators=(",", ":"))
  sys.stdout.write("\n")
  return 0


if __name__ == "__main__":
  sys.exit(main())
