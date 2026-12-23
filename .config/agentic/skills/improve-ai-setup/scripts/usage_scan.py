#!/usr/bin/env python3
"""Measure how Claude Code was used, from the transcripts on this computer.

Usage:
    usage_scan.py [--days 30] [--windows 200000,300000,400000] [--projects <path>]

Prints counts, medians and MCP server names, never transcript text, so two runs
can be compared line by line. Makes no network calls and writes nothing. A session
older than the window counts from its first turn inside it.

Tokens are input-equivalent, a cache read counts 0.1, a cache write 1.25 or 2, an
output token 5. The price difference between models is ignored.
"""

from __future__ import annotations

import argparse
import json
import re
import time
from collections import Counter
from datetime import datetime
from pathlib import Path
from statistics import median
from typing import Any, Iterator

# `Claude Code` compacts about this far below `autoCompactWindow`, seen at 200K and 400K.
COMPACTION_MARGIN = 33_000
# The part of the prompt that stays cached across a compaction, and the size of a summary.
CACHED_PREFIX = 30_000
SUMMARY_TOKENS = 6_000
CACHE_SECONDS = 3_600

SHORT_REPLY_WORDS = set(
    "again ahead and approve approved continue do go it merge ok okay on please "
    "proceed push recommended retry sorry sure the try with yes ναι οκ".split()
)
# What the message before a short reply was waiting for, the first match wins.
REPLY_CAUSES = (
    ("stopped by compaction thrashing", r"thrashing"),
    ("limit, network or sleep", r"usage limit|spend limit|api error|connection lost|went to sleep"),
    ("expired sign-in or locked key", r"/mcp|authenticat|sign.?in|log ?in|1password|signing"),
    ("commit, push, PR or merge approval", r"commit|push|merge|pull request|\bpr\b"),
    ("post outside the terminal", r"\bpost|comment|reply"),
)
PROOF_PROMPT = re.compile(r"\bare you sure\b|\bverify\b|\bdouble.?check\b|\bdid you (test|check)\b", re.I)
SERVER_NAME = re.compile(r"mcp__([\w.-]+?)__")


def seconds(timestamp: str) -> float:
    return datetime.fromisoformat(timestamp.replace("Z", "+00:00")).timestamp()


def records(path: Path, cutoff: str, seen: set[str]) -> Iterator[dict[str, Any]]:
    """Yield the records of a transcript once, a resumed session repeats older ones."""
    with path.open(encoding="utf-8", errors="ignore") as handle:
        for line in handle:
            try:
                record = json.loads(line)
            except ValueError:
                continue
            if not isinstance(record, dict) or (record.get("timestamp") or "") < cutoff:
                continue
            identifier = record.get("uuid")
            if identifier in seen:
                continue
            if identifier:
                seen.add(identifier)
            yield record


def blocks(record: dict[str, Any]) -> list[dict[str, Any]]:
    content = (record.get("message") or {}).get("content")
    if isinstance(content, str):
        return [{"type": "text", "text": content}]
    return [block for block in content or [] if isinstance(block, dict)]


def text_of(record: dict[str, Any]) -> str:
    return " ".join(block.get("text", "") for block in blocks(record) if block.get("type") == "text").strip()


def turn_cost(usage: dict[str, Any]) -> float:
    written = usage.get("cache_creation_input_tokens") or 0
    short_lived = (usage.get("cache_creation") or {}).get("ephemeral_5m_input_tokens") or 0
    return (
        (usage.get("input_tokens") or 0)
        + 0.1 * (usage.get("cache_read_input_tokens") or 0)
        + 1.25 * short_lived
        + 2 * (written - short_lived)
        + 5 * (usage.get("output_tokens") or 0)
    )


def context_size(usage: dict[str, Any]) -> int:
    fields = ("input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens")
    return sum(usage.get(field) or 0 for field in fields)


def is_short_reply(text: str) -> bool:
    words = re.findall(r"\w+", text.lower())
    return 0 < len(words) <= 5 and set(words) <= SHORT_REPLY_WORDS


def reply_cause(previous: str) -> str:
    ending = previous[-700:].lower()
    return next((name for name, pattern in REPLY_CAUSES if re.search(pattern, ending)), "something else")


class Scan:
    def __init__(self, projects: Path, days: int) -> None:
        start = time.time() - days * 86_400
        cutoff = time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime(start))
        self.sessions: dict[str, list[dict[str, Any]]] = {}
        self.subagent_turns: list[dict[str, Any]] = []
        self.replies: Counter[str] = Counter()
        self.waits: list[float] = []
        self.unread_edits: Counter[bool] = Counter()
        self.proof_prompts = 0
        self.server_calls: Counter[str] = Counter()
        self.server_sessions: Counter[str] = Counter()
        self.messages: dict[str, dict[str, Any]] = {}
        seen: set[str] = set()
        for path in sorted(projects.rglob("*.jsonl")):
            if path.stat().st_mtime >= start:
                self.read(path, cutoff, seen)

    def read(self, path: Path, cutoff: str, seen: set[str]) -> None:
        is_subagent = "subagents" in path.parts
        events: list[dict[str, Any]] = []
        listed: set[str] = set()
        previous = ""
        previous_time = 0.0
        for record in records(path, cutoff, seen):
            kind = record.get("type")
            if kind == "assistant":
                self.read_turn(record, self.subagent_turns if is_subagent else events)
                if text_of(record):
                    previous, previous_time = text_of(record), seconds(record["timestamp"])
            elif is_subagent:
                continue
            elif record.get("subtype") == "compact_boundary":
                events.append({"compaction": record.get("compactMetadata") or {}})
            elif kind == "attachment":
                names = (record.get("attachment") or {}).get("addedNames") or []
                listed.update(match[1] for name in names if (match := SERVER_NAME.match(str(name))))
            elif kind == "user" and not record.get("isMeta") and not record.get("isCompactSummary"):
                self.read_prompt(record, previous, previous_time, any("compaction" in event for event in events))
        self.server_sessions.update(listed)
        if any("usage" in event for event in events):
            self.sessions[str(path)] = events

    def read_turn(self, record: dict[str, Any], turns: list[dict[str, Any]]) -> None:
        for block in blocks(record):
            if block.get("type") == "tool_use":
                # `Code Mode` calls servers from inside the code of a `REPL` call.
                source = json.dumps(block.get("input")) if block["name"] == "REPL" else block["name"]
                self.server_calls.update(SERVER_NAME.findall(source))
        message = record["message"]
        usage = message.get("usage") or {}
        if not context_size(usage):
            return
        # One answer is written as several records, the last one holds the full output count.
        turn = self.messages.get(message.get("id"))
        if turn is None:
            turn = {"time": seconds(record["timestamp"])}
            self.messages[message.get("id")] = turn
            turns.append(turn)
        turn["usage"] = usage

    def read_prompt(self, record: dict[str, Any], previous: str, previous_time: float, compacted: bool) -> None:
        for block in blocks(record):
            if block.get("type") == "tool_result" and block.get("is_error"):
                if "has not been read yet" in json.dumps(block.get("content")):
                    self.unread_edits[compacted] += 1
        text = text_of(record)
        # Commands and reminders arrive as user records too, wrapped in tags.
        if not text or text.startswith("<"):
            return
        self.proof_prompts += bool(PROOF_PROMPT.search(text))
        if previous and is_short_reply(text):
            self.replies[reply_cause(previous)] += 1
            self.waits.append(seconds(record["timestamp"]) - previous_time)


def replay(sessions: list[list[dict[str, Any]]], window: int) -> tuple[float, int]:
    """Rerun the real turns at another window, returns tokens per turn and compactions."""
    limit = window - COMPACTION_MARGIN
    cost = 0.0
    compactions = turns = 0
    for events in sessions:
        after = [
            context_size(following["usage"])
            for event, following in zip(events, events[1:])
            if "compaction" in event and "usage" in following
        ]
        real = [context_size(event["usage"]) for event in events if "usage" in event]
        # A session that never compacted has no measured floor, its start plus the usual summary and files.
        floor = median(after) if after else real[0] + 55_000
        context = previous_time = 0.0
        previous_size: int | None = None
        for event in events:
            if "compaction" in event:
                previous_size = None
                continue
            size = context_size(event["usage"])
            growth = 1_000 if previous_size is None else min(max(0, size - previous_size), 60_000)
            previous_size = size
            turns += 1
            cost += 5 * (event["usage"].get("output_tokens") or 0)
            if not context:
                context = size
                cost += 2 * size
            else:
                cost += context * (2 if event["time"] - previous_time > CACHE_SECONDS else 0.1)
                if context + growth > limit:
                    compactions += 1
                    context = floor
                    cost += 5 * SUMMARY_TOKENS + 0.1 * CACHED_PREFIX + 2 * max(0, floor - CACHED_PREFIX)
                else:
                    context += growth
                    cost += 2 * growth
            previous_time = event["time"]
    return cost / max(turns, 1), compactions


def share(part: float, whole: float) -> str:
    return f"{100 * part / whole:.0f}%" if whole else "0%"


def middle(values: list[float]) -> str:
    return f"{median(values):,.0f}" if values else "none"


def report(scan: Scan, days: int, windows: list[int]) -> None:
    sessions = list(scan.sessions.values())
    costs, first, before, after, gaps = [], [], [], [], []
    long_cost = compaction_total = 0.0
    for events in sessions:
        turns = [event["usage"] for event in events if "usage" in event]
        compactions = sum("compaction" in event for event in events)
        costs.append(sum(map(turn_cost, turns)))
        compaction_total += compactions
        long_cost += costs[-1] if compactions > 10 else 0
        first.append(context_size(turns[0]))
        since = 0
        for index, event in enumerate(events):
            if "usage" in event:
                since += 1
                continue
            before.append(event["compaction"].get("preTokens") or 0)
            gaps.append(since)
            since = 0
            if index + 1 < len(events) and "usage" in events[index + 1]:
                after.append(context_size(events[index + 1]["usage"]))
    subagent_cost = sum(turn_cost(turn["usage"]) for turn in scan.subagent_turns)
    total = sum(costs) + subagent_cost
    turn_total = sum("usage" in event for events in sessions for event in events)

    print(f"Last {days} days: {len(sessions)} sessions, {turn_total:,} turns, {len(scan.subagent_turns):,} subagent turns")
    print("\nCost, input-equivalent tokens, an estimate")
    print(f"  per main turn: {sum(costs) / max(turn_total, 1):,.0f}")
    print(f"  subagents: {share(subagent_cost, total)}")
    print(f"  sessions with more than 10 compactions: {share(long_cost, total)}")
    print("\nContext")
    print(f"  first turn of a session, median: {middle(first)}")
    print(f"  compactions: {compaction_total:,.0f}")
    print(f"  turns between compactions, median: {middle(gaps)}, within 8 turns: {share(sum(gap <= 8 for gap in gaps), len(gaps))}")
    print(f"  tokens when one starts and on the turn after it, medians: {middle(before)} and {middle(after)}")
    print(f"  edits refused as not read: {sum(scan.unread_edits.values())}, after a compaction: {scan.unread_edits[True]}")
    print("\nReplay of the same turns at other windows, an estimate")
    for window in windows:
        cost, compactions = replay(sessions, window)
        print(f"  {window:,}: {cost:,.0f} per turn, {compactions:,} compactions")
    print(f"\nShort replies that only unblocked work: {sum(scan.replies.values())}, median wait {middle(scan.waits)} seconds")
    for name, count in scan.replies.most_common():
        print(f"  {name}: {count}")
    print(f"Prompts asking for proof: {scan.proof_prompts}")
    print("\nMCP servers, sessions that listed them and calls")
    for name in sorted(scan.server_sessions, key=lambda name: (scan.server_calls[name], name)):
        print(f"  {name}: {scan.server_sessions[name]} sessions, {scan.server_calls[name]} calls")


def main() -> None:
    parser = argparse.ArgumentParser(description="Measure Claude Code usage from local transcripts.")
    parser.add_argument("--days", type=int, default=30)
    parser.add_argument("--windows", default="200000,300000,400000")
    parser.add_argument("--projects", type=Path, default=Path.home() / ".claude" / "projects")
    arguments = parser.parse_args()
    if not arguments.projects.is_dir():
        parser.error(f"no transcripts folder at {arguments.projects}")
    windows = [int(window) for window in arguments.windows.split(",")]
    report(Scan(arguments.projects, arguments.days), arguments.days, windows)


if __name__ == "__main__":
    main()
