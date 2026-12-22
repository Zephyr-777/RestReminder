#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
RestReminder 2.0 交互式用眼播报生成器

特点：
  1. 离线单文件 HTML（零外链、零第三方依赖、双击即开）。
  2. 支持深色 / 浅色 / 跟随系统主题一键切换。
  3. 内嵌近 30 天完整数据集：支持「今日详情（可切换任意历史日）」「近 7 天周报」「30 天趋势与 24h×14天 深夜热力图」。
  4. 向下兼容 v1 全部历史统计文件，并展示 v2 新增维度（推迟、早退、智能免打扰避让、眨眼节律、深夜精确秒数）。

用法：
  python3 daily_report.py                    # 今天
  python3 daily_report.py --date 2026-12-21  # 指定日期
  python3 daily_report.py --days 30          # 趋势窗口（默认 30 天）
"""

import argparse
import datetime as dt
import json
import math
import re
import subprocess
import sys
from pathlib import Path

HOME = Path.home()
SUPPORT = HOME / "Library/Application Support/RestReminder"
STATS_DIR = SUPPORT / "stats"
SCREENTIME_DIR = SUPPORT / "screentime"
OUT_DIR = SUPPORT / "reports"

PROJECT = Path(__file__).resolve().parent.parent
_LOG_CANDIDATES = [
    HOME / "Library/Logs/RestReminder/debug.log",
    PROJECT / "debug.log",
]
LOG_PATH = next((p for p in _LOG_CANDIDATES if p.exists()), _LOG_CANDIDATES[0])

WEEKDAY_CN = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
EVENT_RE = re.compile(r"^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}) \+0000: (.*)$")


def fmt_hm(seconds):
    seconds = int(round(seconds))
    if seconds < 60:
        return f"{seconds}秒"
    h, m = divmod(seconds // 60, 60)
    if h == 0:
        return f"{m}分钟"
    if m == 0:
        return f"{h}小时"
    return f"{h}小时{m}分"


def blank_day(date_key):
    return {
        "date": date_key,
        "screen": 0,
        "away": 0,
        "paused": 0,
        "night_screen": 0,
        "micro_t": 0,
        "micro_c": 0,
        "micro_rest": 0,
        "micro_snoozed": 0,
        "micro_skipped_early": 0,
        "long_t": 0,
        "long_c": 0,
        "long_rest": 0,
        "long_snoozed": 0,
        "long_skipped": 0,
        "dnd_deferred": 0,
        "blinks": 0,
        "hourly_screen": [0] * 24,
        "hourly_breaks": [0] * 24,
        "first": None,
        "last": None,
        "longest": 0,
        "sessions": 0,
        "version": 1,
        "source": "none",
    }


def parse_log():
    if not LOG_PATH.exists():
        return {}

    local_tz = dt.datetime.now().astimezone().tzinfo
    events = []
    for line in LOG_PATH.read_text(encoding="utf-8", errors="replace").splitlines():
        if "旧日志行" in line:
            continue
        m = EVENT_RE.match(line)
        if not m:
            continue
        try:
            ts = dt.datetime.strptime(m.group(1), "%Y-%m-%d %H:%M:%S")
        except ValueError:
            continue
        ts = ts.replace(tzinfo=dt.timezone.utc).astimezone(local_tz)
        events.append((ts, m.group(2)))

    if not events:
        return {}

    events.sort(key=lambda e: e[0])

    days = {}
    state = "focusing"
    prev_ts = None
    session_run = 0

    for ts, msg in events:
        if prev_ts is not None:
            gap = (ts - prev_ts).total_seconds()
            if gap > 0:
                gap = min(gap, 3600)
                key = prev_ts.strftime("%Y-%m-%d")
                d = days.setdefault(key, blank_day(key))
                hour = prev_ts.hour

                if state in ("focusing", "watching"):
                    d["screen"] += int(gap)
                    d["hourly_screen"][hour] += int(gap)
                    if hour >= 22 or hour < 6:
                        d["night_screen"] += int(gap)
                    session_run += gap
                    d["longest"] = max(d["longest"], int(session_run))
                    if d["first"] is None:
                        d["first"] = prev_ts.strftime("%H:%M")
                    d["last"] = prev_ts.strftime("%H:%M")
                elif state == "micro":
                    d["micro_rest"] += int(gap)
                elif state == "long":
                    d["long_rest"] += int(gap)
                elif state in ("away", "paused"):
                    d["away"] += int(gap)

        if "在场判定" in msg:
            prev_state = state
            if "away" in msg:
                state = "away"
            elif "→ " in msg:
                state = msg.split("→ ")[1].split(" ")[0]
            if state in ("focusing", "watching") and prev_ts is not None:
                if prev_state not in ("focusing", "watching"):
                    key = ts.strftime("%Y-%m-%d")
                    days.setdefault(key, blank_day(key))["sessions"] += 1
        elif "触发微休息" in msg:
            state = "micro"
            key = ts.strftime("%Y-%m-%d")
            d = days.setdefault(key, blank_day(key))
            d["micro_t"] += 1
            d["hourly_breaks"][ts.hour] += 1
        elif "微休息结束" in msg:
            state = "focusing"
            key = ts.strftime("%Y-%m-%d")
            d = days.setdefault(key, blank_day(key))
            if "自然完成=true" in msg:
                d["micro_c"] += 1
        elif "进入循环休息画面" in msg or "进入呼吸休息画面" in msg:
            state = "long"
            key = ts.strftime("%Y-%m-%d")
            d = days.setdefault(key, blank_day(key))
            d["long_t"] += 1
            d["hourly_breaks"][ts.hour] += 1
        elif "循环休息画面结束" in msg or "呼吸休息画面结束" in msg:
            state = "focusing"
            key = ts.strftime("%Y-%m-%d")
            d = days.setdefault(key, blank_day(key))
            d["long_c"] += 1
        elif "转入等待唤醒" in msg:
            state = "away"
        elif "唤醒，大休与微休计时自动重置" in msg:
            state = "focusing"
        elif "判定已休息，计时清零" in msg:
            state = "away"

        if state not in ("focusing", "watching"):
            session_run = 0

        prev_ts = ts

    for d in days.values():
        d["source"] = "log"
    return days


def read_stats(date_key):
    path = STATS_DIR / f"{date_key}.json"
    if not path.exists():
        return None
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return None

    d = blank_day(date_key)
    d["screen"] = int(raw.get("screenSeconds", 0))
    d["away"] = int(raw.get("awaySeconds", 0))
    d["paused"] = int(raw.get("pausedSeconds", 0))
    d["micro_t"] = int(raw.get("microTriggered", 0))
    d["micro_c"] = int(raw.get("microCompleted", 0))
    d["micro_rest"] = int(raw.get("microRestSeconds", 0))
    d["micro_snoozed"] = int(raw.get("microSnoozed", 0))
    d["micro_skipped_early"] = int(raw.get("microSkippedEarly", 0))
    d["long_t"] = int(raw.get("longTriggered", 0))
    d["long_c"] = int(raw.get("longCompleted", 0))
    d["long_rest"] = int(raw.get("longRestSeconds", 0))
    d["long_snoozed"] = int(raw.get("longSnoozed", 0))
    d["long_skipped"] = int(raw.get("longSkipped", 0))
    d["dnd_deferred"] = int(raw.get("deferredByDNDCount", 0))
    d["blinks"] = int(raw.get("blinkCount", 0))

    hs = raw.get("hourlyScreen") or []
    hb = raw.get("hourlyBreaks") or []
    d["hourly_screen"] = [int(x) for x in hs][:24] + [0] * (24 - len(hs[:24]))
    d["hourly_breaks"] = [int(x) for x in hb][:24] + [0] * (24 - len(hb[:24]))

    night_raw = int(raw.get("nightScreenSeconds", 0))
    night_bucket = sum(d["hourly_screen"][22:24]) + sum(d["hourly_screen"][0:6])
    d["night_screen"] = max(night_raw, night_bucket)

    d["first"] = raw.get("firstScreenAt")
    d["last"] = raw.get("lastScreenAt")
    d["longest"] = int(raw.get("longestSessionSeconds", 0))
    d["sessions"] = int(raw.get("sessionCount", 0))
    d["version"] = int(raw.get("version", 1))
    d["source"] = "real" if d["screen"] > 0 else "none"
    return d


def merge_day(real, est):
    if real is None:
        return est
    if est is None:
        return real
    if real["screen"] == 0:
        return est

    m = dict(real)
    m["hourly_screen"] = [max(a, b) for a, b in zip(real["hourly_screen"], est["hourly_screen"])]
    m["screen"] = sum(m["hourly_screen"])
    m["hourly_breaks"] = [max(a, b) for a, b in zip(real["hourly_breaks"], est["hourly_breaks"])]
    m["night_screen"] = sum(m["hourly_screen"][22:24]) + sum(m["hourly_screen"][0:6])
    m["micro_t"] = max(real["micro_t"], est["micro_t"])
    m["micro_c"] = max(real["micro_c"], est["micro_c"])
    m["micro_rest"] = max(real["micro_rest"], est["micro_rest"])
    m["long_t"] = max(real["long_t"], est["long_t"])
    m["long_c"] = max(real["long_c"], est["long_c"])
    m["long_rest"] = max(real["long_rest"], est["long_rest"])
    m["longest"] = max(real["longest"], est["longest"])
    m["sessions"] = max(real["sessions"], est["sessions"])
    m["away"] = max(real["away"], est["away"])
    m["paused"] = max(real["paused"], est["paused"])
    m["first"] = min(filter(None, [real["first"], est["first"]]), default=None)
    m["last"] = max(filter(None, [real["last"], est["last"]]), default=None)
    m["source"] = "mixed"
    return m


def refresh_screentime(date_key, max_age_min=15):
    if date_key != dt.date.today().isoformat():
        return
    out = SCREENTIME_DIR / f"{date_key}.json"
    try:
        if out.exists():
            age = (dt.datetime.now().timestamp() - out.stat().st_mtime) / 60
            if age < max_age_min:
                return
    except OSError:
        pass

    script = Path(__file__).with_name("screentime.py")
    if not script.exists():
        return
    try:
        subprocess.run(
            [sys.executable, str(script), "--date", date_key],
            capture_output=True,
            timeout=60,
            cwd=str(Path(__file__).resolve().parent),
        )
    except (subprocess.SubprocessError, OSError):
        pass


def read_screentime(date_key):
    path = SCREENTIME_DIR / f"{date_key}.json"
    if not path.exists():
        return None
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return None
    if not raw.get("totalSeconds"):
        return None
    return raw


def compute_score(d):
    screen = d["screen"]
    longest = d["longest"]
    bt = d["micro_t"] + d["long_t"]
    bd = d["micro_c"] + d["long_c"]
    comp = (bd / bt * 100.0) if bt else None
    night = d["night_screen"]

    s_time = min(screen / 3600.0 / 6.0, 1.0) * 30.0
    s_streak = min(longest / 60.0 / 45.0, 1.0) * 25.0
    s_rest = 12.0 if comp is None else (1.0 - comp / 100.0) * 25.0
    s_night = min(night / 3600.0, 1.0) * 20.0
    score = int(round(s_time + s_streak + s_rest + s_night))
    return score, {
        "time": round(s_time, 1),
        "streak": round(s_streak, 1),
        "rest": round(s_rest, 1),
        "night": round(s_night, 1),
    }, comp


def build_payload(target_date, days_window, log_days):
    records = []
    for i in range(days_window - 1, -1, -1):
        d0 = target_date - dt.timedelta(days=i)
        key = d0.isoformat()
        real = read_stats(key)
        est = log_days.get(key)
        merged = merge_day(real, est) or blank_day(key)
        st = read_screentime(key)
        score, parts, comp = compute_score(merged)

        merged["weekday"] = WEEKDAY_CN[d0.weekday()]
        merged["shortDate"] = d0.strftime("%m/%d")
        merged["labelDate"] = d0.strftime("%Y年%m月%d日")
        merged["score"] = score
        merged["parts"] = parts
        merged["compliance"] = round(comp, 1) if comp is not None else None
        merged["screentime"] = st
        records.append(merged)

    return {
        "targetDate": target_date.isoformat(),
        "generatedAt": dt.datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
        "days": records,
    }


HTML_TEMPLATE = r"""<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8"/>
<meta name="viewport" content="width=device-width, initial-scale=1"/>
<title>RestReminder 2.0 · 用眼播报</title>
<style>
:root {
  --bg: #f5f7fb;
  --surface: #ffffff;
  --surface-2: #eef2f7;
  --ink: #171c26;
  --ink-2: #525d70;
  --ink-3: #838fa3;
  --line: rgba(23, 28, 38, 0.08);
  --accent: #0ea5a0;
  --accent-soft: rgba(14, 165, 160, 0.13);
  --blue: #2563eb;
  --amber: #e68a1e;
  --amber-soft: rgba(230, 138, 30, 0.14);
  --green: #16a34a;
  --red: #dc2626;
  --shadow: 0 2px 10px rgba(15, 23, 42, 0.05), 0 1px 2px rgba(15, 23, 42, 0.04);
  --r-lg: 22px;
  --r-md: 14px;
}

[data-theme="dark"] {
  --bg: #0b0f17;
  --surface: #131925;
  --surface-2: #1a2232;
  --ink: #f1f5f9;
  --ink-2: #9aa7bd;
  --ink-3: #68768f;
  --line: rgba(255, 255, 255, 0.08);
  --accent: #5eead4;
  --accent-soft: rgba(94, 234, 212, 0.14);
  --blue: #60a5fa;
  --amber: #f5b461;
  --amber-soft: rgba(245, 180, 97, 0.15);
  --green: #4ade80;
  --red: #f87171;
  --shadow: 0 6px 24px rgba(0, 0, 0, 0.35);
}

* { box-sizing: border-box; -webkit-font-smoothing: antialiased; }
body {
  margin: 0;
  background: var(--bg);
  color: var(--ink);
  font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Hiragino Sans GB", sans-serif;
  font-size: 14px;
  line-height: 1.55;
  transition: background .25s ease, color .25s ease;
}

.wrap { max-width: 1140px; margin: 0 auto; padding: 32px 24px 72px; }

/* 顶栏 */
.topbar {
  display: flex; align-items: center; justify-content: space-between;
  gap: 16px; flex-wrap: wrap; margin-bottom: 24px;
}
.brand h1 {
  margin: 0; font-size: 28px; font-weight: 700; letter-spacing: -0.5px;
  display: flex; align-items: center; gap: 10px;
}
.brand .ver {
  font-size: 11px; font-weight: 600; color: var(--accent);
  background: var(--accent-soft); padding: 3px 9px; border-radius: 999px;
}
.brand .sub { color: var(--ink-2); font-size: 13px; margin-top: 4px; }

.controls { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }

.seg-tabs {
  display: inline-flex; background: var(--surface); padding: 4px;
  border-radius: 12px; border: 1px solid var(--line); box-shadow: var(--shadow);
}
.seg-tabs button {
  border: none; background: transparent; color: var(--ink-2);
  padding: 7px 14px; border-radius: 9px; font-size: 13px; font-weight: 500;
  cursor: pointer; transition: all .18s ease;
}
.seg-tabs button.active {
  background: var(--accent-soft); color: var(--accent); font-weight: 600;
}

.icon-btn {
  border: 1px solid var(--line); background: var(--surface); color: var(--ink);
  padding: 8px 12px; border-radius: 11px; font-size: 12.5px; font-weight: 500;
  cursor: pointer; box-shadow: var(--shadow); display: inline-flex; align-items: center; gap: 6px;
}
.icon-btn:hover { border-color: var(--accent); }

/* 日期选择器 */
.day-nav {
  display: flex; align-items: center; justify-content: space-between;
  gap: 12px; flex-wrap: wrap;
  background: var(--surface); border: 1px solid var(--line);
  border-radius: 16px; padding: 12px 18px; margin-bottom: 20px; box-shadow: var(--shadow);
}
.day-nav .left { display: flex; align-items: center; gap: 10px; }
.day-nav select {
  background: var(--surface-2); color: var(--ink); border: 1px solid var(--line);
  border-radius: 9px; padding: 6px 10px; font-size: 13.5px; font-weight: 600;
}
.nav-arrow {
  border: 1px solid var(--line); background: var(--surface-2); color: var(--ink);
  width: 30px; height: 30px; border-radius: 8px; cursor: pointer; font-weight: 600;
}
.nav-arrow:disabled { opacity: 0.35; cursor: not-allowed; }
.grade-pill {
  display: inline-flex; align-items: center; gap: 7px;
  padding: 5px 13px; border-radius: 999px; font-size: 12.5px; font-weight: 600;
}

/* 栅格与卡片 */
.grid { display: grid; gap: 16px; margin-bottom: 18px; }
.g4 { grid-template-columns: repeat(4, 1fr); }
.g2 { grid-template-columns: 1.15fr 0.85fr; }
.g2-eq { grid-template-columns: 1fr 1fr; }
@media (max-width: 920px) { .g4, .g2, .g2-eq { grid-template-columns: 1fr 1fr; } }
@media (max-width: 620px) { .g4, .g2, .g2-eq { grid-template-columns: 1fr; } }

.card {
  background: var(--surface); border: 1px solid var(--line);
  border-radius: var(--r-lg); padding: 22px 24px; box-shadow: var(--shadow);
}
.card-title {
  display: flex; align-items: center; justify-content: space-between;
  gap: 8px; margin-bottom: 14px;
}
.card-title h3 { margin: 0; font-size: 15px; font-weight: 600; }
.card-title .meta { font-size: 12px; color: var(--ink-3); }

/* KPI */
.kpi {
  background: var(--surface); border: 1px solid var(--line);
  border-radius: var(--r-md); padding: 18px 20px; box-shadow: var(--shadow);
  display: flex; flex-direction: column; gap: 5px;
}
.kpi .label { font-size: 12px; color: var(--ink-2); }
.kpi .val { font-size: 29px; font-weight: 650; letter-spacing: -0.8px; font-variant-numeric: tabular-nums; }
.kpi .unit { font-size: 13px; font-weight: 400; color: var(--ink-3); margin-left: 3px; }
.kpi .foot { font-size: 12px; color: var(--ink-3); }

/* 标签组 */
.chips { display: flex; flex-wrap: wrap; gap: 8px; margin-top: 12px; }
.chip {
  display: inline-flex; align-items: center; gap: 5px;
  padding: 4px 10px; border-radius: 999px; font-size: 12px; font-weight: 500;
  background: var(--surface-2); color: var(--ink-2);
}
.chip b { color: var(--ink); }

/* 进度条 */
.bar-row { margin-bottom: 14px; }
.bar-row .top { display: flex; justify-content: space-between; font-size: 13px; margin-bottom: 6px; }
.bar-row .top .sub { color: var(--ink-2); font-variant-numeric: tabular-nums; }
.track { height: 9px; border-radius: 999px; background: var(--surface-2); overflow: hidden; }
.track i { display: block; height: 100%; border-radius: 999px; transition: width .35s ease; }

/* 图例 */
.legend { display: flex; flex-direction: column; gap: 11px; justify-content: center; }
.legend .row { display: flex; align-items: center; gap: 10px; font-size: 13px; }
.legend .sw { width: 11px; height: 11px; border-radius: 3px; flex: none; }
.legend .val { margin-left: auto; color: var(--ink-2); font-variant-numeric: tabular-nums; }
.legend .val b { color: var(--ink); }

/* 24小时柱图与热力图 */
.tooltip-box {
  position: fixed; pointer-events: none; z-index: 999;
  background: rgba(15, 23, 42, 0.94); color: #f8fafc;
  padding: 7px 11px; border-radius: 9px; font-size: 12px; line-height: 1.45;
  box-shadow: 0 8px 20px rgba(0, 0, 0, 0.35); opacity: 0; transition: opacity .12s ease;
  white-space: nowrap;
}

.heatmap-wrap { overflow-x: auto; }
.heatmap {
  display: grid; grid-template-columns: 74px repeat(24, minmax(22px, 1fr)) 54px;
  gap: 4px; align-items: center; min-width: 720px;
}
.hm-head { font-size: 10.5px; color: var(--ink-3); text-align: center; font-variant-numeric: tabular-nums; }
.hm-head.night { color: var(--amber); font-weight: 600; }
.hm-date {
  font-size: 12px; color: var(--ink-2); font-variant-numeric: tabular-nums;
  cursor: pointer; padding: 3px 6px; border-radius: 6px;
}
.hm-date:hover { background: var(--accent-soft); color: var(--accent); }
.hm-cell {
  height: 22px; border-radius: 5px; cursor: pointer;
  transition: transform .12s ease, outline .12s ease;
}
.hm-cell:hover { transform: scale(1.16); outline: 1.5px solid var(--accent); z-index: 2; }
.hm-sum { font-size: 11.5px; color: var(--ink-2); text-align: right; font-variant-numeric: tabular-nums; }

/* 应用列表 */
.app-row {
  display: grid; grid-template-columns: 128px 1fr 82px 44px;
  gap: 12px; align-items: center; padding: 7px 0; font-size: 13px;
}
.app-row .nm { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.app-row .bar { height: 8px; border-radius: 999px; background: var(--surface-2); overflow: hidden; }
.app-row .bar i { display: block; height: 100%; border-radius: 999px; }
.app-row .tm { text-align: right; color: var(--ink-2); font-variant-numeric: tabular-nums; font-size: 12.5px; }
.app-row .pc { text-align: right; color: var(--ink-3); font-variant-numeric: tabular-nums; font-size: 12px; }

/* 洞察卡片 */
.insight-list { display: grid; grid-template-columns: repeat(2, 1fr); gap: 12px; }
@media (max-width: 700px) { .insight-list { grid-template-columns: 1fr; } }
.insight {
  background: var(--surface-2); border-radius: 13px; padding: 14px 16px;
  display: flex; gap: 11px; align-items: flex-start;
}
.insight .ico { font-size: 18px; line-height: 1.2; }
.insight b { display: block; font-size: 13px; margin-bottom: 3px; }
.insight p { margin: 0; font-size: 12.5px; color: var(--ink-2); }

.note { font-size: 12px; color: var(--ink-3); margin-top: 10px; line-height: 1.6; }
footer { text-align: center; color: var(--ink-3); font-size: 12px; margin-top: 34px; line-height: 1.8; }
.hidden { display: none !important; }
</style>
</head>
<body>
<div class="tooltip-box" id="tip"></div>
<div class="wrap">

  <div class="topbar">
    <div class="brand">
      <h1>用眼健康播报 <span class="ver">RestReminder 2.0</span></h1>
      <div class="sub" id="genSub"></div>
    </div>
    <div class="controls">
      <div class="seg-tabs" id="tabBar">
        <button class="active" data-tab="day">今日详情</button>
        <button data-tab="week">近 7 天周报</button>
        <button data-tab="month">30 天与深夜热力图</button>
      </div>
      <button class="icon-btn" id="themeBtn">🌓 切换主题</button>
    </div>
  </div>

  <!-- ========== TAB 1: 单日详情 ========== -->
  <section id="tab-day">
    <div class="day-nav">
      <div class="left">
        <button class="nav-arrow" id="prevDayBtn" title="前一天">‹</button>
        <select id="daySelect"></select>
        <button class="nav-arrow" id="nextDayBtn" title="后一天">›</button>
        <span id="dayWeekday" style="color:var(--ink-2);font-size:13px"></span>
      </div>
      <div id="dayGradeBadge" class="grade-pill"></div>
    </div>

    <div class="grid g4" id="dayKpis"></div>

    <div class="card" style="margin-bottom:18px">
      <div class="card-title">
        <h3>24 小时用眼强度分布</h3>
        <span class="meta">青蓝 = 日间用眼 · 琥珀 = 深夜用眼（22:00–06:00）· 悬停看明细</span>
      </div>
      <div id="dayBars24"></div>
      <div class="note" id="daySourceNote"></div>
    </div>

    <div class="grid g2">
      <div class="card">
        <div class="card-title">
          <h3>一天的时间构成</h3>
          <span class="meta">屏幕用眼 / 大休 / 微休 / 离开</span>
        </div>
        <div style="display:flex;gap:24px;align-items:center;flex-wrap:wrap">
          <div style="flex:0 0 216px;max-width:216px" id="dayDonut"></div>
          <div class="legend" style="flex:1;min-width:200px" id="dayLegend"></div>
        </div>
      </div>

      <div class="card">
        <div class="card-title">
          <h3>双轨护眼执行与行为漏斗</h3>
          <span class="meta">微休息 + 大休息 + 眨眼节律</span>
        </div>
        <div id="dayBreakBars"></div>
        <div class="chips" id="dayBehaviorChips"></div>
      </div>
    </div>

    <div class="grid g2">
      <div class="card">
        <div class="card-title">
          <h3>眼疲劳风险指数</h3>
          <span class="meta">总时长 30 / 连续 25 / 休息缺口 25 / 深夜 20</span>
        </div>
        <div style="display:flex;gap:22px;align-items:center;flex-wrap:wrap">
          <div style="flex:0 0 200px;max-width:200px" id="dayGauge"></div>
          <div style="flex:1;min-width:210px" id="dayRiskParts"></div>
        </div>
      </div>

      <div class="card">
        <div class="card-title">
          <h3>当日 vs 近 7 天日均</h3>
          <span class="meta">横向基准对照</span>
        </div>
        <div id="dayCompare"></div>
      </div>
    </div>

    <div class="card" id="dayScreenTimeCard"></div>
  </section>

  <!-- ========== TAB 2: 近 7 天周报 ========== -->
  <section id="tab-week" class="hidden">
    <div class="grid g4" id="weekKpis"></div>

    <div class="grid g2-eq">
      <div class="card">
        <div class="card-title">
          <h3>近 7 天日间 vs 深夜用眼</h3>
          <span class="meta">堆叠展示每日熬夜占比 · 点击柱子跳转当日</span>
        </div>
        <div id="weekStackChart"></div>
      </div>

      <div class="card">
        <div class="card-title">
          <h3>近 7 天风险指数与休息达成率</h3>
          <span class="meta">越低越健康（风险）· 越高越护眼（达成率）</span>
        </div>
        <div id="weekRiskChart"></div>
      </div>
    </div>

    <div class="card">
      <div class="card-title">
        <h3>本周用眼节奏洞察</h3>
        <span class="meta">基于最近 7 天真实本机数据自动归纳</span>
      </div>
      <div class="insight-list" id="weekInsights"></div>
    </div>
  </section>

  <!-- ========== TAB 3: 30 天趋势与深夜热力图 ========== -->
  <section id="tab-month" class="hidden">
    <div class="card" style="margin-bottom:18px">
      <div class="card-title">
        <h3>近 14 天 × 24 小时作息与深夜用眼热力图</h3>
        <span class="meta">点击任意日期可跳转至当日详情 · 22:00–05:00 以暖琥珀高亮</span>
      </div>
      <div class="heatmap-wrap" id="circadianHeatmap"></div>
    </div>

    <div class="card">
      <div class="card-title">
        <h3>近 30 天用眼时长趋势</h3>
        <span class="meta">实心点 = 实时秒级统计 · 空心点 = 日志估算 · 点击节点查看当日</span>
      </div>
      <div id="monthTrend"></div>
      <div class="note">口径升级说明：RestReminder 2.0 修复了旧版中「早退跳过微休息仍重置最长连续用眼」的问题，因此升级后的「最长连续用眼」与风险评分将更真实反映连续盯屏负荷。</div>
    </div>
  </section>

  <footer>
    RestReminder 2.0 · 全部数据 100% 本地采集与渲染，零网络上传<br/>
    统计口径：屏幕用眼 = 判定为在场用眼的秒数（含视频/会议）；深夜用眼 = 22:00–06:00 累计用眼
  </footer>
</div>

<script>
const DATA = __PAYLOAD_JSON__;

// ---------- 主题切换 ----------
const root = document.documentElement;
function applyTheme(t) {
  root.setAttribute("data-theme", t);
  localStorage.setItem("rr_report_theme", t);
  document.getElementById("themeBtn").textContent = t === "dark" ? "☀️ 浅色模式" : "🌙 深色模式";
}
(function initTheme() {
  const saved = localStorage.getItem("rr_report_theme");
  const prefDark = window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches;
  applyTheme(saved || (prefDark ? "dark" : "light"));
})();
document.getElementById("themeBtn").addEventListener("click", () => {
  applyTheme(root.getAttribute("data-theme") === "dark" ? "light" : "dark");
});

// ---------- 格式化与工具 ----------
function fmtHM(sec) {
  sec = Math.round(sec || 0);
  if (sec < 60) return sec + "秒";
  const mTotal = Math.floor(sec / 60);
  const h = Math.floor(mTotal / 60);
  const m = mTotal % 60;
  if (h === 0) return m + "分钟";
  if (m === 0) return h + "小时";
  return h + "小时" + m + "分";
}
function fmtH(sec) { return ((sec || 0) / 3600).toFixed(1); }
function pct(a, b) { return b ? Math.round((a / b) * 100) : 0; }
function gradeInfo(score) {
  if (score < 25) return { grade: "优秀", color: "#16a34a", bg: "rgba(22,163,74,0.14)", msg: "今天眼睛得到了很好的照顾，保持这个节奏。" };
  if (score < 45) return { grade: "良好", color: "#2563eb", bg: "rgba(37,99,235,0.14)", msg: "整体健康，继续稳住微休息达成率。" };
  if (score < 70) return { grade: "需注意", color: "#e68a1e", bg: "rgba(230,138,30,0.15)", msg: "连续用眼或深夜用眼偏多，建议多配合预热条休息。" };
  return { grade: "偏疲劳", color: "#dc2626", bg: "rgba(220,38,38,0.15)", msg: "今天眼部负荷偏高，建议尽快补一次完整大休息。" };
}

// 悬停提示
const tipEl = document.getElementById("tip");
function bindTips(container) {
  container.querySelectorAll("[data-tip]").forEach(el => {
    el.addEventListener("mouseenter", e => {
      tipEl.innerHTML = el.getAttribute("data-tip");
      tipEl.style.opacity = "1";
    });
    el.addEventListener("mousemove", e => {
      const x = Math.min(window.innerWidth - tipEl.offsetWidth - 14, e.clientX + 14);
      const y = Math.max(10, e.clientY - tipEl.offsetHeight - 12);
      tipEl.style.left = x + "px";
      tipEl.style.top = y + "px";
    });
    el.addEventListener("mouseleave", () => { tipEl.style.opacity = "0"; });
  });
}

// ---------- Tab 切换 ----------
const tabs = ["day", "week", "month"];
function switchTab(name) {
  tabs.forEach(t => {
    document.getElementById("tab-" + t).classList.toggle("hidden", t !== name);
  });
  document.querySelectorAll("#tabBar button").forEach(btn => {
    btn.classList.toggle("active", btn.getAttribute("data-tab") === name);
  });
}
document.querySelectorAll("#tabBar button").forEach(btn => {
  btn.addEventListener("click", () => switchTab(btn.getAttribute("data-tab")));
});

// ---------- 单日选择器 ----------
const days = DATA.days;
let currentIdx = Math.max(0, days.findIndex(d => d.date === DATA.targetDate));
if (currentIdx < 0) currentIdx = days.length - 1;

document.getElementById("genSub").textContent =
  `生成时间 ${DATA.generatedAt} · 包含近 ${days.length} 天本地数据，可自由切换任意一天`;

const daySelect = document.getElementById("daySelect");
days.slice().reverse().forEach((d, revIdx) => {
  const realIdx = days.length - 1 - revIdx;
  const opt = document.createElement("option");
  opt.value = realIdx;
  opt.textContent = `${d.date}（${d.weekday}）${d.screen > 0 ? " · " + fmtH(d.screen) + "h" : " · 无记录"}`;
  daySelect.appendChild(opt);
});
daySelect.addEventListener("change", () => {
  currentIdx = parseInt(daySelect.value, 10);
  renderDay();
});
document.getElementById("prevDayBtn").addEventListener("click", () => {
  if (currentIdx > 0) { currentIdx--; renderDay(); }
});
document.getElementById("nextDayBtn").addEventListener("click", () => {
  if (currentIdx < days.length - 1) { currentIdx++; renderDay(); }
});

function jumpToDay(idx) {
  currentIdx = idx;
  switchTab("day");
  renderDay();
  window.scrollTo({ top: 0, behavior: "smooth" });
}

// ---------- SVG 绘制 ----------
function svgBars24(day) {
  const W = 780, H = 215, padL = 38, padB = 26, padT = 14;
  const iw = W - padL - 8, ih = H - padB - padT;
  const slot = iw / 24, bw = slot * 0.58;
  const peak = Math.ceil(Math.max(...day.hourly_screen, 900) / 900) * 900;

  let s = `<svg viewBox="0 0 ${W} ${H}" width="100%">`;
  for (let i = 0; i < 4; i++) {
    const gy = padT + ih * i / 3;
    const v = Math.round(peak * (1 - i / 3) / 60);
    s += `<line x1="${padL}" y1="${gy.toFixed(1)}" x2="${W - 8}" y2="${gy.toFixed(1)}" stroke="var(--line)" stroke-width="1"/>`;
    s += `<text x="${padL - 8}" y="${(gy + 4).toFixed(1)}" text-anchor="end" font-size="11" fill="var(--ink-3)">${v}m</text>`;
  }
  day.hourly_screen.forEach((v, h) => {
    const x = padL + h * slot + (slot - bw) / 2;
    const bh = v <= 0 ? 0 : Math.max(3, ih * v / peak);
    const y = padT + ih - bh;
    const isNight = (h >= 22 || h < 6);
    const col = v <= 0 ? "var(--surface-2)" : (isNight ? "var(--amber)" : (v / peak > 0.6 ? "var(--blue)" : "var(--accent)"));
    const brk = day.hourly_breaks[h] || 0;
    const tip = `${String(h).padStart(2, "0")}:00–${String(h).padStart(2, "0")}:59<br>用眼 <b>${fmtHM(v)}</b> · 休息 <b>${brk} 次</b>${isNight ? " · 🌙 深夜" : ""}`;
    s += `<rect x="${x.toFixed(1)}" y="${y.toFixed(1)}" width="${bw.toFixed(1)}" height="${bh.toFixed(1)}" rx="5" fill="${col}" data-tip="${tip}"/>`;
    if (h % 3 === 0 || h === 23) {
      s += `<text x="${(x + bw / 2).toFixed(1)}" y="${H - 7}" text-anchor="middle" font-size="11" fill="${isNight ? "var(--amber)" : "var(--ink-3)"}">${h}h</text>`;
    }
  });
  s += `</svg>`;
  return s;
}

function svgDonut(segs) {
  const size = 216, thick = 26, r = (size - thick) / 2, c = 2 * Math.PI * r, cx = size / 2;
  const total = segs.reduce((a, b) => a + b.val, 0) || 1;
  let off = 0;
  let s = `<svg viewBox="0 0 ${size} ${size}" width="100%">`;
  s += `<circle cx="${cx}" cy="${cx}" r="${r.toFixed(1)}" fill="none" stroke="var(--surface-2)" stroke-width="${thick}"/>`;
  segs.forEach(seg => {
    if (seg.val <= 0) return;
    const len = (seg.val / total) * c;
    const draw = Math.max(len - (len > 8 ? 3 : 0), 0.8);
    s += `<circle cx="${cx}" cy="${cx}" r="${r.toFixed(1)}" fill="none" stroke="${seg.color}" stroke-width="${thick}" stroke-dasharray="${draw.toFixed(1)} ${(c - draw).toFixed(1)}" stroke-dashoffset="${(-off).toFixed(1)}" transform="rotate(-90 ${cx} ${cx})" data-tip="${seg.label}：<b>${fmtHM(seg.val)}</b>（${pct(seg.val, total)}%）"/>`;
    off += len;
  });
  s += `<text x="${cx}" y="${cx - 4}" text-anchor="middle" font-size="11.5" fill="var(--ink-3)">活跃总跨度</text>`;
  s += `<text x="${cx}" y="${cx + 18}" text-anchor="middle" font-size="18" font-weight="650" fill="var(--ink)">${fmtH(total)}h</text>`;
  s += `</svg>`;
  return s;
}

function svgGauge(score, color) {
  const W = 200, H = 136, cx = 100, cy = 114, r = 78, w = 16;
  function arc(a1d, a2d, stroke) {
    const a1 = a1d * Math.PI / 180, a2 = a2d * Math.PI / 180;
    const x1 = cx + r * Math.cos(a1), y1 = cy - r * Math.sin(a1);
    const x2 = cx + r * Math.cos(a2), y2 = cy - r * Math.sin(a2);
    return `<path d="M ${x1.toFixed(1)} ${y1.toFixed(1)} A ${r} ${r} 0 0 0 ${x2.toFixed(1)} ${y2.toFixed(1)}" fill="none" stroke="${stroke}" stroke-width="${w}" stroke-linecap="round"/>`;
  }
  const ang = 180 * (1 - Math.min(Math.max(score, 0), 100) / 100);
  let s = `<svg viewBox="0 0 ${W} ${H}" width="100%">`;
  s += arc(180, 0, "var(--surface-2)");
  if (ang < 179.5) s += arc(180, ang, color);
  s += `<text x="${cx - r}" y="${cy + 18}" text-anchor="middle" font-size="10.5" fill="var(--ink-3)">0</text>`;
  s += `<text x="${cx + r}" y="${cy + 18}" text-anchor="middle" font-size="10.5" fill="var(--ink-3)">100</text>`;
  s += `<text x="${cx}" y="${cy - 30}" text-anchor="middle" font-size="38" font-weight="700" fill="var(--ink)">${score}</text>`;
  s += `<text x="${cx}" y="${cy - 8}" text-anchor="middle" font-size="11.5" fill="var(--ink-3)">眼疲劳风险分</text>`;
  s += `</svg>`;
  return s;
}

// ---------- 渲染 TAB 1: 单日详情 ----------
function renderDay() {
  const d = days[currentIdx];
  daySelect.value = currentIdx;
  document.getElementById("prevDayBtn").disabled = (currentIdx <= 0);
  document.getElementById("nextDayBtn").disabled = (currentIdx >= days.length - 1);
  document.getElementById("dayWeekday").textContent = `${d.labelDate} · ${d.weekday}`;

  const g = gradeInfo(d.score);
  const badge = document.getElementById("dayGradeBadge");
  badge.style.background = g.bg;
  badge.style.color = g.color;
  badge.innerHTML = `<span style="width:8px;height:8px;border-radius:50%;background:${g.color};display:inline-block"></span> 用眼状态 · ${g.grade}（${d.score}/100）`;

  const restTotal = d.micro_rest + d.long_rest;
  const bt = d.micro_t + d.long_t;
  const bd = d.micro_c + d.long_c;
  const nightPct = pct(d.night_screen, d.screen);

  document.getElementById("dayKpis").innerHTML = `
    <div class="kpi">
      <div class="label">🖥️ 屏幕使用时间</div>
      <div class="val">${fmtH(d.screen)}<span class="unit">小时</span></div>
      <div class="foot">首次 ${d.first || "--:--"} · 末次 ${d.last || "--:--"} · 深夜 ${fmtHM(d.night_screen)} (${nightPct}%)</div>
    </div>
    <div class="kpi">
      <div class="label">☕️ 休息总时长</div>
      <div class="val">${Math.round(restTotal / 60)}<span class="unit">分钟</span></div>
      <div class="foot">微休 ${fmtHM(d.micro_rest)} · 大休 ${fmtHM(d.long_rest)}</div>
    </div>
    <div class="kpi">
      <div class="label">⏱️ 最长连续用眼</div>
      <div class="val">${Math.round(d.longest / 60)}<span class="unit">分钟</span></div>
      <div class="foot">共 ${d.sessions} 段会话${d.version < 2 ? " · v1 旧口径" : " · v2 真实连续口径"}</div>
    </div>
    <div class="kpi">
      <div class="label">✅ 休息达成率</div>
      <div class="val">${d.compliance !== null ? Math.round(d.compliance) : "--"}<span class="unit">%</span></div>
      <div class="foot">完成 ${bd} / ${bt} 次休息</div>
    </div>`;

  const barsEl = document.getElementById("dayBars24");
  barsEl.innerHTML = svgBars24(d);
  bindTips(barsEl);

  const srcMap = {
    real: `数据来自实时秒级记账（统计区间 ${d.first || "--:--"} – ${d.last || "--:--"}）。`,
    mixed: `数据由实时秒级记账与历史日志补齐合并而成。`,
    log: `该日无实时统计文件，数据由 debug.log 事件回溯估算。`,
    none: `当日暂无用眼记录。`
  };
  document.getElementById("daySourceNote").textContent = srcMap[d.source] || "";

  // Donut + Legend
  const segs = [
    { label: "屏幕用眼", val: d.screen, color: "var(--blue)" },
    { label: "大休息", val: d.long_rest, color: "var(--green)" },
    { label: "微休息", val: d.micro_rest, color: "var(--accent)" },
    { label: "离开 / 未用眼", val: d.away, color: "var(--ink-3)" }
  ].filter(x => x.val > 0);
  const donutEl = document.getElementById("dayDonut");
  donutEl.innerHTML = svgDonut(segs.length ? segs : [{ label: "暂无数据", val: 1, color: "var(--surface-2)" }]);
  bindTips(donutEl);

  const sumSeg = segs.reduce((a, b) => a + b.val, 0) || 1;
  document.getElementById("dayLegend").innerHTML = (segs.length ? segs : [{ label: "暂无数据", val: 0, color: "var(--surface-2)" }]).map(s => `
    <div class="row">
      <span class="sw" style="background:${s.color}"></span>
      <span>${s.label}</span>
      <span class="val"><b>${fmtHM(s.val)}</b> · ${pct(s.val, sumSeg)}%</span>
    </div>`).join("");

  // Dual-track bars + v2 behavior chips
  const mRate = d.micro_t ? pct(d.micro_c, d.micro_t) : 0;
  const lRate = d.long_t ? pct(d.long_c, d.long_t) : 0;
  document.getElementById("dayBreakBars").innerHTML = `
    <div class="bar-row">
      <div class="top"><span>🌱 微休息（15秒泪膜重涂）</span><span class="sub">${d.micro_c} / ${d.micro_t} 次（${d.micro_t ? mRate + "%" : "—"}）</span></div>
      <div class="track"><i style="width:${mRate}%;background:var(--accent)"></i></div>
    </div>
    <div class="bar-row">
      <div class="top"><span>☕️ 大休息（深度恢复）</span><span class="sub">${d.long_c} / ${d.long_t} 次（${d.long_t ? lRate + "%" : "—"}）</span></div>
      <div class="track"><i style="width:${lRate}%;background:var(--green)"></i></div>
    </div>`;

  const chips = [
    `<span>😌 眨眼节律 <b>${d.blinks}</b> 次</span>`,
    `<span>⏳ 推迟休息 <b>${d.micro_snoozed + d.long_snoozed}</b> 次</span>`,
    `<span>⚡ 早退/跳过 <b>${d.micro_skipped_early + d.long_skipped}</b> 次</span>`,
    `<span>🛡️ 会议/全屏避让 <b>${d.dnd_deferred}</b> 次</span>`
  ];
  document.getElementById("dayBehaviorChips").innerHTML = chips.map(c => `<div class="chip">${c}</div>`).join("");

  // Risk gauge & breakdown
  document.getElementById("dayGauge").innerHTML = svgGauge(d.score, g.color);
  const p = d.parts;
  const partList = [
    { name: "总用眼时长", v: p.time, cap: 30, desc: fmtHM(d.screen) },
    { name: "最长连续用眼", v: p.streak, cap: 25, desc: fmtHM(d.longest) },
    { name: "休息缺口", v: p.rest, cap: 25, desc: d.compliance !== null ? `达成 ${Math.round(d.compliance)}%` : "无记录" },
    { name: "深夜用眼", v: p.night, cap: 20, desc: fmtHM(d.night_screen) }
  ];
  document.getElementById("dayRiskParts").innerHTML = partList.map(item => {
    const w = Math.min(100, Math.round(item.v / item.cap * 100));
    const col = w < 40 ? "var(--green)" : (w < 70 ? "var(--amber)" : "var(--red)");
    return `<div class="bar-row" style="margin-bottom:11px">
      <div class="top"><span>${item.name}</span><span class="sub">${item.desc} · ${item.v}/${item.cap}</span></div>
      <div class="track"><i style="width:${w}%;background:${col}"></i></div>
    </div>`;
  }).join("") + `<div class="note" style="margin-top:6px">${g.msg}</div>`;

  // Today vs prev 7 days average
  const prev7 = days.slice(Math.max(0, currentIdx - 7), currentIdx).filter(x => x.screen > 0);
  const avg = fn => prev7.length ? prev7.reduce((a, b) => a + fn(b), 0) / prev7.length : null;
  const compVals = prev7.filter(x => x.compliance !== null);
  const avgComp = compVals.length ? compVals.reduce((a, b) => a + b.compliance, 0) / compVals.length : null;

  const cmpItems = [
    { name: "用眼时长", t: d.screen / 3600, a: avg(x => x.screen / 3600), fmt: v => v.toFixed(1) + " 小时", col: "var(--blue)" },
    { name: "深夜用眼", t: d.night_screen / 3600, a: avg(x => x.night_screen / 3600), fmt: v => v.toFixed(1) + " 小时", col: "var(--amber)" },
    { name: "眼疲劳风险分", t: d.score, a: avg(x => x.score), fmt: v => Math.round(v) + " 分", col: g.color },
    { name: "休息达成率", t: d.compliance, a: avgComp, fmt: v => Math.round(v) + "%", col: "var(--green)" }
  ];
  document.getElementById("dayCompare").innerHTML = cmpItems.map(c => {
    const scale = Math.max(c.t || 0, c.a || 0, 0.1);
    const w1 = c.t !== null ? Math.round(c.t / scale * 100) : 0;
    const w2 = c.a !== null ? Math.round(c.a / scale * 100) : 0;
    return `<div style="margin-bottom:15px">
      <div style="display:flex;justify-content:space-between;font-size:12.5px;margin-bottom:5px">
        <span>${c.name}</span>
        <span style="color:var(--ink-2)">当日 <b style="color:var(--ink)">${c.t !== null ? c.fmt(c.t) : "--"}</b> · 近7日均 ${c.a !== null ? c.fmt(c.a) : "--"}</span>
      </div>
      <div class="track" style="height:7px;margin-bottom:4px"><i style="width:${w1}%;background:${c.col}"></i></div>
      <div class="track" style="height:7px"><i style="width:${w2}%;background:var(--ink-3);opacity:0.45"></i></div>
    </div>`;
  }).join("");

  // Apple ScreenTime card
  const stEl = document.getElementById("dayScreenTimeCard");
  if (!d.screentime) {
    stEl.innerHTML = `<div class="card-title"><h3>Apple 屏幕使用时间 · 分应用明细</h3><span class="meta">可选增强模块</span></div>
      <div class="note" style="margin-top:0">当前未读取到 macOS <code>knowledgeC.db</code> 分应用数据。如需开启，请在「系统设置 → 隐私与安全性 → 完全磁盘访问权限」中授权运行终端或 RestReminder，然后运行 <code>python3 ~/Library/Application\\ Support/RestReminder/tools/screentime.py --days 7</code>。</div>`;
  } else {
    const st = d.screentime;
    const apps = (st.apps || []).slice(0, 6);
    const peakA = Math.max(...apps.map(a => a.seconds), 1);
    const rows = apps.map((a, i) => `
      <div class="app-row">
        <span class="nm" title="${a.bundle}">${a.name}</span>
        <span class="bar"><i style="width:${Math.round(a.seconds / peakA * 100)}%;background:${i === 0 ? "var(--blue)" : "var(--accent)"}"></i></span>
        <span class="tm">${fmtHM(a.seconds)}</span>
        <span class="pc">${pct(a.seconds, st.totalSeconds)}%</span>
      </div>`).join("");
    stEl.innerHTML = `<div class="card-title"><h3>Apple 屏幕使用时间 · 分应用明细</h3><span class="meta">${st.appCount || 0} 个应用 · 切换 ${st.switches || 0} 次</span></div>
      <div style="font-size:26px;font-weight:650;margin-bottom:10px">${fmtH(st.totalSeconds)} <span style="font-size:13px;font-weight:400;color:var(--ink-3)">小时 · 系统前台口径（本工具在场口径 ${fmtHM(d.screen)}）</span></div>
      ${rows}`;
  }
}

// ---------- 渲染 TAB 2: 近 7 天周报 ----------
function renderWeek() {
  const wk = days.slice(-7);
  const active = wk.filter(d => d.screen > 0);
  const totScreen = wk.reduce((a, b) => a + b.screen, 0);
  const totNight = wk.reduce((a, b) => a + b.night_screen, 0);
  const totMicroC = wk.reduce((a, b) => a + b.micro_c, 0);
  const totLongC = wk.reduce((a, b) => a + b.long_c, 0);
  const totDnd = wk.reduce((a, b) => a + b.dnd_deferred, 0);
  const compDays = active.filter(d => d.compliance !== null);
  const avgComp = compDays.length ? Math.round(compDays.reduce((a, b) => a + b.compliance, 0) / compDays.length) : 0;
  const avgDaily = active.length ? totScreen / active.length : 0;

  document.getElementById("weekKpis").innerHTML = `
    <div class="kpi">
      <div class="label">🗓️ 近 7 天总用眼</div>
      <div class="val">${fmtH(totScreen)}<span class="unit">小时</span></div>
      <div class="foot">活跃 ${active.length} 天 · 日均 ${fmtHM(avgDaily)}</div>
    </div>
    <div class="kpi">
      <div class="label">🌙 深夜用眼累计</div>
      <div class="val">${fmtH(totNight)}<span class="unit">小时</span></div>
      <div class="foot">占本周用眼 ${pct(totNight, totScreen)}%（22:00–06:00）</div>
    </div>
    <div class="kpi">
      <div class="label">✅ 周均休息达成率</div>
      <div class="val">${avgComp}<span class="unit">%</span></div>
      <div class="foot">完成微休 ${totMicroC} 次 · 大休 ${totLongC} 次</div>
    </div>
    <div class="kpi">
      <div class="label">🛡️ 智能防打扰护航</div>
      <div class="val">${totDnd}<span class="unit">次</span></div>
      <div class="foot">会议/通话/全屏自动顺延不打断</div>
    </div>`;

  // 7日堆叠柱图（日间 vs 深夜）
  const W = 500, H = 220, padL = 34, padB = 28, padT = 16;
  const iw = W - padL - 10, ih = H - padB - padT;
  const peak = Math.max(...wk.map(d => d.screen), 3600) * 1.15;
  const slot = iw / wk.length, bw = slot * 0.5;
  let stackSvg = `<svg viewBox="0 0 ${W} ${H}" width="100%">`;
  for (let i = 0; i < 4; i++) {
    const gy = padT + ih * i / 3;
    const hVal = (peak * (1 - i / 3) / 3600).toFixed(0);
    stackSvg += `<line x1="${padL}" y1="${gy}" x2="${W - 8}" y2="${gy}" stroke="var(--line)"/>`;
    stackSvg += `<text x="${padL - 7}" y="${gy + 4}" text-anchor="end" font-size="10.5" fill="var(--ink-3)">${hVal}h</text>`;
  }
  wk.forEach((d, idx) => {
    const realIdx = days.length - wk.length + idx;
    const x = padL + idx * slot + (slot - bw) / 2;
    const daySec = Math.max(0, d.screen - d.night_screen);
    const totalH = ih * d.screen / peak;
    const nightH = ih * d.night_screen / peak;
    const dayH = Math.max(0, totalH - nightH);
    const yTop = padT + ih - totalH;
    const tip = `${d.date}（${d.weekday}）<br>总计 <b>${fmtHM(d.screen)}</b><br>日间 ${fmtHM(daySec)} · 深夜 ${fmtHM(d.night_screen)}`;
    stackSvg += `<g style="cursor:pointer" onclick="jumpToDay(${realIdx})" data-tip="${tip}">`;
    if (nightH > 0) {
      stackSvg += `<rect x="${x}" y="${yTop}" width="${bw}" height="${nightH}" rx="4" fill="var(--amber)"/>`;
    }
    if (dayH > 0) {
      stackSvg += `<rect x="${x}" y="${yTop + nightH}" width="${bw}" height="${dayH}" rx="4" fill="var(--blue)"/>`;
    }
    stackSvg += `<text x="${x + bw / 2}" y="${H - 8}" text-anchor="middle" font-size="11" fill="var(--ink-2)">${d.shortDate}</text></g>`;
  });
  stackSvg += `</svg>`;
  const stBox = document.getElementById("weekStackChart");
  stBox.innerHTML = stackSvg;
  bindTips(stBox);

  // 7日风险分与达成率双折线
  let riskSvg = `<svg viewBox="0 0 ${W} ${H}" width="100%">`;
  for (let i = 0; i <= 4; i++) {
    const gy = padT + ih * i / 4;
    riskSvg += `<line x1="${padL}" y1="${gy}" x2="${W - 8}" y2="${gy}" stroke="var(--line)"/>`;
    riskSvg += `<text x="${padL - 7}" y="${gy + 4}" text-anchor="end" font-size="10.5" fill="var(--ink-3)">${100 - i * 25}</text>`;
  }
  const stepX = iw / Math.max(wk.length - 1, 1);
  const px = i => padL + i * stepX;
  const py = v => padT + ih * (1 - Math.min(100, Math.max(0, v)) / 100);

  const riskPts = wk.map((d, i) => `${px(i).toFixed(1)},${py(d.score).toFixed(1)}`).join(" ");
  const compPts = wk.map((d, i) => `${px(i).toFixed(1)},${py(d.compliance ?? 0).toFixed(1)}`).join(" ");
  riskSvg += `<polyline points="${compPts}" fill="none" stroke="var(--green)" stroke-width="2.3" stroke-dasharray="5 4"/>`;
  riskSvg += `<polyline points="${riskPts}" fill="none" stroke="var(--amber)" stroke-width="2.6"/>`;
  wk.forEach((d, i) => {
    const tip = `${d.date}（${d.weekday}）<br>风险分 <b>${d.score}</b> · 休息达成率 <b>${d.compliance !== null ? Math.round(d.compliance) + "%" : "—"}</b>`;
    riskSvg += `<circle cx="${px(i)}" cy="${py(d.score)}" r="4.5" fill="var(--amber)" data-tip="${tip}"/>`;
    riskSvg += `<circle cx="${px(i)}" cy="${py(d.compliance ?? 0)}" r="4" fill="var(--green)" data-tip="${tip}"/>`;
    riskSvg += `<text x="${px(i)}" y="${H - 8}" text-anchor="middle" font-size="11" fill="var(--ink-2)">${d.shortDate}</text>`;
  });
  riskSvg += `</svg>`;
  const rBox = document.getElementById("weekRiskChart");
  rBox.innerHTML = riskSvg;
  bindTips(rBox);

  // 周度自动洞察
  const hourSums = Array(24).fill(0);
  wk.forEach(d => d.hourly_screen.forEach((v, h) => hourSums[h] += v));
  const peakHour = hourSums.indexOf(Math.max(...hourSums));
  const heaviest = active.slice().sort((a, b) => b.screen - a.screen)[0];
  const healthiest = active.slice().sort((a, b) => a.score - b.score)[0];

  const insights = [
    {
      ico: "⏰",
      title: `本周最高频用眼时段：${String(peakHour).padStart(2, "0")}:00 – ${String(peakHour).padStart(2, "0")}:59`,
      body: `近 7 天在该小时累计用眼 ${fmtHM(hourSums[peakHour])}。${peakHour >= 22 || peakHour < 6 ? "属于深夜高负荷窗口，强烈建议开启自动「琥珀暖夜」护眼模式。" : "在该时段配合 15 分钟微休息最能降低干眼积累。"}`
    },
    {
      ico: "🌙",
      title: `深夜用眼占比 ${pct(totNight, totScreen)}%（共 ${fmtHM(totNight)}）`,
      body: pct(totNight, totScreen) >= 25
        ? "夜间盯着高对比屏幕会显著降低眨眼率并抑制褪黑素，22:00 后自动切暖光与 4-7-8 呼吸能有效减压。"
        : "作息节律较为健康，夜间蓝光暴露控制良好。"
    },
    {
      ico: "🏆",
      title: healthiest ? `护眼最佳日：${healthiest.date}（风险 ${healthiest.score}）` : "继续积累本周数据",
      body: heaviest ? `负荷最高日为 ${heaviest.date}（用眼 ${fmtHM(heaviest.screen)}）。可点击上方柱状图对比这两天的休息节奏差异。` : ""
    },
    {
      ico: "💡",
      title: `周均休息达成率 ${avgComp}%`,
      body: avgComp < 65
        ? "建议开启「休息前 15 秒悬浮预热条」与「2 秒防误触保护」：手头忙时先点 +2 分钟推迟，而不是直接跳过，达成率会大幅提升。"
        : "休息节律执行得非常稳定，眼睛的泪膜重涂得到了持续保障。"
    }
  ];
  document.getElementById("weekInsights").innerHTML = insights.map(it => `
    <div class="insight">
      <div class="ico">${it.ico}</div>
      <div><b>${it.title}</b><p>${it.body}</p></div>
    </div>`).join("");
}

// ---------- 渲染 TAB 3: 30 天趋势与 14 天深夜热力图 ----------
function renderMonth() {
  // 14 天 × 24 小时热力图
  const recent14 = days.slice(-14).reverse();
  let hm = `<div class="heatmap">`;
  hm += `<div class="hm-head">日期</div>`;
  for (let h = 0; h < 24; h++) {
    const isNight = (h >= 22 || h < 6);
    hm += `<div class="hm-head ${isNight ? "night" : ""}">${h}</div>`;
  }
  hm += `<div class="hm-head">合计</div>`;

  recent14.forEach(d => {
    const realIdx = days.findIndex(x => x.date === d.date);
    hm += `<div class="hm-date" onclick="jumpToDay(${realIdx})">${d.shortDate} ${d.weekday.slice(1)}</div>`;
    for (let h = 0; h < 24; h++) {
      const v = d.hourly_screen[h] || 0;
      const ratio = Math.min(1, v / 3600);
      const isNight = (h >= 22 || h < 6);
      let bg = "var(--surface-2)";
      if (v > 0) {
        const alpha = (0.18 + ratio * 0.82).toFixed(2);
        bg = isNight ? `rgba(235, 145, 40, ${alpha})` : `rgba(20, 168, 160, ${alpha})`;
      }
      const tip = `${d.date} ${String(h).padStart(2, "0")}:00<br>用眼 <b>${fmtHM(v)}</b>${isNight ? " · 🌙 深夜" : ""}`;
      hm += `<div class="hm-cell" style="background:${bg}" onclick="jumpToDay(${realIdx})" data-tip="${tip}"></div>`;
    }
    hm += `<div class="hm-sum">${fmtH(d.screen)}h</div>`;
  });
  hm += `</div>`;
  const hmBox = document.getElementById("circadianHeatmap");
  hmBox.innerHTML = hm;
  bindTips(hmBox);

  // 30 天折线趋势
  const W = 820, H = 240, padL = 36, padR = 14, padB = 28, padT = 16;
  const iw = W - padL - padR, ih = H - padB - padT;
  const hrs = days.map(d => d.screen / 3600);
  const peak = Math.max(...hrs, 2) * 1.2;
  const step = iw / Math.max(days.length - 1, 1);
  const px = i => padL + i * step;
  const py = v => padT + ih - ih * (v / peak);

  let tr = `<svg viewBox="0 0 ${W} ${H}" width="100%">
    <defs><linearGradient id="mGrad" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0%" stop-color="var(--accent)" stop-opacity="0.28"/>
      <stop offset="100%" stop-color="var(--accent)" stop-opacity="0"/>
    </linearGradient></defs>`;
  for (let i = 0; i < 4; i++) {
    const gy = padT + ih * i / 3;
    const val = (peak * (1 - i / 3)).toFixed(0);
    tr += `<line x1="${padL}" y1="${gy}" x2="${W - padR}" y2="${gy}" stroke="var(--line)"/>`;
    tr += `<text x="${padL - 8}" y="${gy + 4}" text-anchor="end" font-size="11" fill="var(--ink-3)">${val}h</text>`;
  }
  const poly = days.map((d, i) => `${px(i).toFixed(1)},${py(d.screen / 3600).toFixed(1)}`).join(" ");
  const area = `${padL},${padT + ih} ${poly} ${px(days.length - 1).toFixed(1)},${padT + ih}`;
  tr += `<polygon points="${area}" fill="url(#mGrad)"/>`;
  tr += `<polyline points="${poly}" fill="none" stroke="var(--accent)" stroke-width="2.4" stroke-linejoin="round" stroke-linecap="round"/>`;
  days.forEach((d, i) => {
    const isReal = d.source === "real" || d.source === "mixed";
    const fill = isReal ? "var(--accent)" : "var(--surface)";
    const tip = `${d.date}（${d.weekday}）<br>用眼 <b>${fmtHM(d.screen)}</b> · 风险分 <b>${d.score}</b><br>点击查看当日详情`;
    tr += `<circle cx="${px(i).toFixed(1)}" cy="${py(d.screen / 3600).toFixed(1)}" r="${i === days.length - 1 ? 5.5 : 4}" fill="${fill}" stroke="var(--accent)" stroke-width="2" style="cursor:pointer" onclick="jumpToDay(${i})" data-tip="${tip}"/>`;
    if (days.length <= 16 || i % 3 === 0 || i === days.length - 1) {
      tr += `<text x="${px(i).toFixed(1)}" y="${H - 8}" text-anchor="middle" font-size="10.5" fill="var(--ink-3)">${d.shortDate}</text>`;
    }
  });
  tr += `</svg>`;
  const trBox = document.getElementById("monthTrend");
  trBox.innerHTML = tr;
  bindTips(trBox);
}

renderDay();
renderWeek();
renderMonth();
</script>
</body>
</html>
"""


def main():
    ap = argparse.ArgumentParser(description="RestReminder 2.0 交互式用眼播报生成器")
    ap.add_argument("--date", default=None, help="YYYY-MM-DD，默认今天")
    ap.add_argument("--days", type=int, default=30, help="嵌入趋势窗口天数（默认 30）")
    ap.add_argument("--out", default=None, help="输出 html 路径")
    args = ap.parse_args()

    today = dt.date.today()
    target = dt.date.fromisoformat(args.date) if args.date else today
    key = target.isoformat()

    refresh_screentime(key)
    log_days = parse_log()

    payload = build_payload(target, max(14, args.days), log_days)
    safe_json = json.dumps(payload, ensure_ascii=False).replace("</", "<\\/")
    html = HTML_TEMPLATE.replace("__PAYLOAD_JSON__", safe_json)

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    out = Path(args.out) if args.out else OUT_DIR / f"{key}.html"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(html, encoding="utf-8")

    today_rec = payload["days"][-1]
    print(f"已生成交互式用眼播报：{out}")
    print(f"  日期 {key} · 用眼 {fmt_hm(today_rec['screen'])} · 深夜 {fmt_hm(today_rec['night_screen'])} · 风险 {today_rec['score']}/100")


if __name__ == "__main__":
    main()
