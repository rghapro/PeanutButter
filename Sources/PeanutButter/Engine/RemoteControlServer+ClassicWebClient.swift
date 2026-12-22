import Foundation

// MARK: - Embedded Classic Remote Web Client (Preserved v1.8.1 3-Column Dashboard)

extension RemoteControlServer {
    static func buildClassicRemoteWebClientHTML(cspNonce: String) -> String {
        """
    <!DOCTYPE html>
    <html lang="en">
    <head>
      <meta charset="utf-8" />
      <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no" />
      <title>PeanutButter Remote</title>
      <style>
        :root {
          color-scheme: dark;
          --bg: #0f1115;
          --card: #181b22;
          --border: #2a2f3a;
          --accent: #35c46b;
          --blue: #3aa0ff;
          --red: #f04854;
          --amber: #f5a623;
          --text: #f3f5f8;
          --muted: #8b93a6;
          --setlist-w: 250px;
          --mixer-w: 350px;
          --dock-h: 310px;
        }
        * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
        ::-webkit-scrollbar { width: 8px; height: 8px; }
        ::-webkit-scrollbar-track { background: #12151c; border-radius: 999px; }
        ::-webkit-scrollbar-thumb { background: #303747; border-radius: 999px; border: 2px solid #12151c; }
        ::-webkit-scrollbar-thumb:hover { background: #434d63; }
        ::-webkit-scrollbar-thumb:active { background: #55617a; }
        ::-webkit-scrollbar-corner { background: transparent; }
        @supports not selector(::-webkit-scrollbar) {
          * { scrollbar-width: thin; scrollbar-color: #303747 #12151c; }
        }
        body {
          margin: 0; font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
          background: var(--bg); color: var(--text); padding: 10px 14px; padding-bottom: 28px;
        }
        .header {
          display: flex; justify-content: space-between; align-items: center; gap: 10px;
          margin-bottom: 8px; flex-shrink: 0;
        }
        .brand { font-weight: 800; font-size: 14px; letter-spacing: 0.4px; }
        .header-right { display: flex; align-items: center; gap: 8px; }
        .timeline-select {
          padding: 4px 8px; border-radius: 8px; border: 1px solid var(--border);
          background: #181b22; color: var(--text); font-size: 11.5px; font-weight: 700;
        }
        .badge {
          font-size: 11px; font-weight: 700; padding: 4px 8px; border-radius: 999px;
          background: #232834; color: var(--muted); white-space: nowrap;
        }
        .badge.ok { background: rgba(53,196,107,0.16); color: var(--accent); }
        .is-hidden { display: none !important; }
        .card-head-row {
          display: flex; align-items: center; justify-content: space-between; gap: 8px;
        }
        .card-head-left {
          display: flex; align-items: center; gap: 8px; min-width: 0;
        }
        .collapse-btn {
          width: 24px; height: 24px; padding: 0; border-radius: 6px;
          background: #222732; border: 1px solid var(--border); color: var(--muted);
          font-size: 12px; font-weight: 800; line-height: 1;
          display: inline-flex; align-items: center; justify-content: center;
          flex-shrink: 0; cursor: pointer;
        }
        .collapse-btn:hover { background: #2c3342; color: var(--text); }
        .summary-pill {
          font-size: 11px; font-weight: 700; padding: 2px 8px; border-radius: 999px;
          background: #232834; color: var(--muted); white-space: nowrap;
          overflow: hidden; text-overflow: ellipsis;
          font-variant-numeric: tabular-nums;
        }
        .summary-pill.pad-on {
          background: rgba(53,196,107,0.18); color: #42ef7f;
          border: 1px solid rgba(53,196,107,0.45);
        }
        .collapsed-rail {
          background: var(--card); border: 1px solid var(--border); border-radius: 10px;
          display: flex; align-items: center; justify-content: space-between; gap: 8px;
          padding: 9px 12px; width: 100%; color: var(--muted); cursor: pointer;
        }
        .collapsed-rail:hover { background: #1f242e; border-color: #3d4558; color: var(--text); }
        .collapsed-rail.is-hidden { display: none !important; }
        .collapsed-rail-label {
          font-size: 11px; font-weight: 800; letter-spacing: 0.8px;
          text-transform: uppercase; color: var(--muted); white-space: nowrap;
        }
        .collapsed-rail-chev { font-size: 12px; font-weight: 800; color: var(--muted); }
        .card {
          background: var(--card); border: 1px solid var(--border);
          border-radius: 10px; padding: 10px 12px; margin-bottom: 10px;
        }
        .song-head {
          display: flex; flex-wrap: wrap; justify-content: space-between; align-items: baseline; gap: 8px;
        }
        .song-title-wrap { display: flex; align-items: baseline; gap: 8px; min-width: 0; }
        .song-title { font-size: 17px; font-weight: 800; margin: 0; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
        .song-artist { font-size: 12px; color: var(--muted); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
        .song-meta { font-size: 12px; color: var(--muted); font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }
        .transport {
          display: grid; grid-template-columns: repeat(4, 1fr); gap: 7px; margin-top: 8px;
        }
        button {
          border: none; border-radius: 8px; padding: 10px 8px; font-weight: 700;
          font-size: 13px; color: var(--text); background: #262b36; cursor: pointer;
        }
        button:active:not(:disabled) { transform: scale(0.97); }
        button:disabled { cursor: not-allowed; }
        button.play { background: var(--accent); color: #09140d; grid-column: span 2; }
        button.span2 { grid-column: span 2; }
        button.playing { background: var(--amber); color: #161005; }
        button.fade { background: rgba(240,72,84,0.2); color: #ff7a84; border: 1px solid rgba(240,72,84,0.35); }
        button.loop-active { background: rgba(77,163,255,0.22); color: var(--blue); border: 1px solid var(--blue); }
        button.stop-click { background: rgba(64,191,242,0.18); color: #40bff2; border: 1px solid rgba(64,191,242,0.55); }
        .section-title { font-size: 10.5px; font-weight: 800; letter-spacing: 0.8px; color: var(--muted); margin: 0 0 6px 0; text-transform: uppercase; }
        .sections-head { display: flex; justify-content: space-between; align-items: center; gap: 8px; margin-bottom: 6px; }
        .active-sec-pill { font-size: 11px; font-weight: 700; color: var(--blue); }
        .sections-grid { display: flex; flex-wrap: wrap; gap: 5px; }
        .sec-btn {
          padding: 6px 10px; font-size: 11.5px; background: #222732;
          border: 1px solid var(--border); border-left-width: 3px;
        }
        .sec-btn.active { background: var(--blue); color: #061320; border-color: var(--blue); }
        .sec-btn.queued { background: rgba(242,179,61,0.22); color: var(--amber); border-color: var(--amber); }

        /* Timeline (Waveform / Progress Bar / None) */
        .timeline-card { padding: 8px 10px; }
        .timeline-meta {
          display: flex; justify-content: space-between; align-items: center; gap: 8px;
          font-size: 11px; color: var(--muted); margin-bottom: 5px;
        }
        .timeline-mono { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }
        #waveformCanvas {
          display: block; width: 100%; height: 54px; border-radius: 7px;
          background: #0c0e14; border: 1px solid #242936; cursor: pointer;
        }
        .prog-track {
          position: relative; width: 100%; height: 26px; border-radius: 6px;
          background: #0c0e14; border: 1px solid #262c38; overflow: hidden; cursor: pointer;
        }
        .prog-fill {
          position: absolute; top: 0; bottom: 0; left: 0; width: 0%;
          background: rgba(255,255,255,0.13); pointer-events: none;
        }
        .prog-needle {
          position: absolute; top: 0; bottom: 0; left: 0%; width: 2px;
          background: #f3f5f8; box-shadow: 0 0 4px rgba(0,0,0,0.7);
          transform: translateX(-50%); pointer-events: none;
        }
        .prog-ticks { position: absolute; inset: 0; pointer-events: none; }
        .prog-seg {
          position: absolute; top: 0; bottom: 0;
          display: flex; align-items: center; justify-content: center;
          padding: 0 3px; overflow: hidden; white-space: nowrap;
          font-size: 10px; font-weight: 800; letter-spacing: 0.2px;
          color: rgba(243,245,248,0.88);
          border-left: 1px solid rgba(255,255,255,0.16);
          box-sizing: border-box;
        }
        .prog-seg:first-child { border-left: none; }
        .prog-seg.active { color: #ffffff; box-shadow: inset 0 0 0 1px rgba(255,255,255,0.42); }
        .prog-seg.queued { box-shadow: inset 0 0 0 1.5px var(--amber); }

        /* Setlist */
        .setlist-item {
          display: flex; justify-content: space-between; align-items: center; gap: 8px;
          padding: 8px 9px; border-radius: 8px; background: #1e222b; margin-bottom: 5px;
          cursor: pointer; border: 1px solid transparent; font-size: 12.5px;
        }
        .setlist-item.active { border-color: var(--accent); background: rgba(53,196,107,0.1); }
        .setlist-artist { font-size: 11px; color: var(--muted); }
        .setlist-meta { font-size: 11px; color: var(--muted); white-space: nowrap; }

        /* Cap-only Custom Horizontal Fader & Pan Controls */
        .hfader-well {
          position: relative; width: 100%; height: 22px; display: flex; align-items: center;
          touch-action: pan-y; cursor: default; user-select: none;
        }
        .hfader-well.pan-compact { height: 14px; }
        .hfader-track {
          position: relative; width: 100%; height: 4px; border-radius: 999px;
          background: #0c0e14; border: 1px solid #242936; pointer-events: none;
        }
        .hfader-well.pan-compact .hfader-track { height: 3px; }
        .hfader-fill {
          position: absolute; top: 0; bottom: 0; left: 0; border-radius: 999px;
          background: var(--blue); pointer-events: none;
        }
        .hfader-well.master-fader .hfader-fill { background: var(--accent); }
        .hfader-well.pan-fader .hfader-fill { background: #7890b0; }
        .hfader-tick {
          position: absolute; top: -3px; bottom: -3px; width: 1px;
          background: rgba(255,255,255,0.25); pointer-events: none;
        }
        .hfader-cap {
          position: absolute; top: 50%; width: 16px; height: 18px;
          transform: translate(-50%, -50%);
          left: calc(var(--p, 0.8) * (100% - 16px) + 8px);
          border-radius: 4px; pointer-events: auto; touch-action: none; cursor: ew-resize;
          background: linear-gradient(to bottom, #4e5668, #2e3442 60%, #222631);
          border: 1px solid rgba(255,255,255,0.32);
          box-shadow: 0 1px 4px rgba(0,0,0,0.65);
          display: flex; align-items: center; justify-content: center;
        }
        .hfader-cap::after { content: ""; position: absolute; inset: -7px -5px; }
        .hfader-cap-line { width: 2px; height: 10px; border-radius: 1px; background: #f3f5f8; }
        .hfader-well.master-fader .hfader-cap-line { background: #42ef7f; }
        .hfader-well.pan-fader .hfader-cap { width: 13px; height: 15px; }
        .hfader-well.pan-fader .hfader-cap { left: calc(var(--p, 0.5) * (100% - 13px) + 6.5px); }
        .hfader-well.pan-fader .hfader-cap-line { height: 8px; background: #cfd8e8; }
        .hfader-well.pan-compact .hfader-cap { width: 11px; height: 13px; }
        .hfader-well.pan-compact .hfader-cap { left: calc(var(--p, 0.5) * (100% - 11px) + 5.5px); }
        .hfader-cap.grabbing {
          border-color: var(--blue);
          box-shadow: 0 0 0 2px rgba(58,160,255,0.35), 0 2px 6px rgba(0,0,0,0.75);
        }

        /* Side Mixer Rows */
        .track-item { padding: 6px 0; border-bottom: 1px solid #222631; }
        .track-item:last-child { border-bottom: none; }
        .track-row {
          display: grid; grid-template-columns: 78px 1fr 27px 27px; gap: 7px; align-items: center;
        }
        .track-name-wrap { min-width: 0; }
        .track-name { font-size: 12.5px; font-weight: 700; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
        .bus-out {
          display: inline-block; font-size: 9.5px; font-weight: 700; color: var(--muted);
          font-family: ui-monospace, SFMono-Regular, Menlo, monospace; margin-top: 1px;
        }
        .fader-meter-col { display: flex; flex-direction: column; gap: 3px; min-width: 0; }
        .pan-subrow {
          display: grid; grid-template-columns: 78px 28px 1fr 34px; gap: 6px; align-items: center;
          margin-top: 3px;
        }
        .pan-label { grid-column: 2; font-size: 9.5px; font-weight: 800; color: var(--muted); letter-spacing: 0.4px; }
        .pan-val {
          font-size: 10px; font-weight: 700; color: var(--muted); text-align: right;
          font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
        }
        input[type=password] {
          width: 100%; padding: 10px 12px; border-radius: 8px; border: 1px solid var(--border);
          background: #101218; color: var(--text); font-size: 14px; margin-bottom: 10px;
        }
        .mini-btn { padding: 5px 0; font-size: 11px; border-radius: 6px; font-weight: 800; }
        .mini-btn.muted { background: var(--red); color: white; }
        .mini-btn.soloed { background: var(--amber); color: #161005; }
        .mini-btn.solo-safe { box-shadow: inset 0 0 0 1.5px var(--amber); color: var(--amber); }

        /* GPU-accelerated Horizontal Stereo VU Meters */
        .vu-hpair { display: flex; flex-direction: column; gap: 2px; width: 100%; }
        .vu-hbar {
          position: relative; width: 100%; height: 3.5px; border-radius: 2px; overflow: hidden;
          background: linear-gradient(to right, #2ad468 0%, #35c46b 68%, #f5b923 86%, #f04854 100%);
        }
        .vu-hmask {
          position: absolute; inset: 0; background: #10131a;
          transform-origin: right center; transform: scaleX(1); will-change: transform;
        }

        /* Compact Pad Player */
        .pad-header { display: flex; justify-content: space-between; align-items: center; gap: 8px; margin-bottom: 7px; }
        .pad-head-left { display: flex; align-items: center; gap: 8px; min-width: 0; flex: 1; }
        .pad-actions { display: flex; gap: 6px; shrink: 0; }
        .pad-fire {
          padding: 5px 12px; font-size: 11px; font-weight: 800; letter-spacing: 0.6px;
          background: #1d2028; color: #42ef7f; border: 1.5px solid #303644; border-radius: 7px;
        }
        .pad-fire.active {
          background: rgba(53,196,107,0.14); color: #42ef7f;
          border-color: #35c46b; box-shadow: 0 0 10px rgba(53,196,107,0.2);
        }
        .pad-link { padding: 5px 9px; font-size: 11px; font-weight: 800; background: #1d2028; color: #7a8396; border: 1px solid #303644; border-radius: 7px; }
        .pad-link.linked { background: rgba(53,196,107,0.14); color: #42ef7f; border-color: rgba(53,196,107,0.5); }
        select.pad-select {
          flex: 1; max-width: 210px; min-width: 110px; padding: 5px 8px; border-radius: 7px;
          border: 1px solid var(--border); background: #101218; color: var(--text); font-size: 12px; font-weight: 600;
        }
        .keys-grid { display: grid; grid-template-columns: repeat(6, 1fr); gap: 5px; margin-bottom: 7px; }
        .key-btn { padding: 7px 2px; font-size: 12px; font-weight: 700; background: #20242d; border: 1px solid #303644; border-radius: 6px; color: var(--text); }
        .key-btn.selected { border-color: rgba(255,255,255,0.35); }
        .key-btn.active { background: rgba(53,196,107,0.2); color: #42ef7f; border-color: #35c46b; box-shadow: 0 0 8px rgba(53,196,107,0.18); }
        .key-btn.locked-target { border-color: rgba(53,196,107,0.65); }
        .key-btn.locked { opacity: 0.28; background: #161920; color: #697080; }
        .pad-bottom-row {
          display: flex; flex-wrap: wrap; align-items: center; gap: 10px;
        }
        .pad-vol-group { display: flex; align-items: center; gap: 7px; flex: 1 1 160px; min-width: 130px; }
        .pad-pan-group { display: flex; align-items: center; gap: 6px; flex: 0 1 140px; min-width: 115px; }
        .pad-ms-group { display: flex; align-items: center; gap: 5px; flex-shrink: 0; }
        .pad-ms-group .mini-btn { width: 28px; }
        .pad-sub-label { font-size: 10px; font-weight: 800; color: var(--muted); letter-spacing: 0.4px; flex-shrink: 0; }

        /* Mixer Card Header Controls */
        .mixer-topbar {
          display: flex; justify-content: space-between; align-items: center; gap: 8px;
          margin-bottom: 8px; flex-wrap: wrap; flex-shrink: 0;
        }
        .seg-tabs {
          display: inline-flex; background: #10131a; border: 1px solid var(--border);
          border-radius: 8px; padding: 2px; gap: 2px;
        }
        .seg-tab {
          padding: 4px 10px; font-size: 11px; font-weight: 800; border-radius: 6px;
          background: transparent; color: var(--muted); letter-spacing: 0.3px;
        }
        .seg-tab.active { background: #263144; color: #ffffff; }
        .mixer-top-right { display: flex; align-items: center; gap: 8px; }
        .hint-txt { font-size: 10.5px; color: var(--muted); }
        .layout-btn {
          padding: 4px 10px; font-size: 11px; font-weight: 700; border-radius: 7px;
          background: #202531; border: 1px solid var(--border); color: var(--text);
        }
        .layout-btn.active { background: rgba(58,160,255,0.18); color: var(--blue); border-color: rgba(58,160,255,0.5); }

        /* Horizontal Console Strips (Cap-Only Vertical Fader Dragging) */
        .console-rack {
          display: flex; align-items: stretch; gap: 8px; width: 100%; height: 100%; min-height: 215px;
        }
        .console-divider { width: 1px; background: var(--border); flex-shrink: 0; margin: 4px 0; }
        .console-scroll {
          flex: 1; display: flex; gap: 7px; overflow-x: auto; overflow-y: hidden;
          padding-bottom: 0; align-items: stretch; min-width: 0;
          scrollbar-width: none; -ms-overflow-style: none;
        }
        .console-scroll::-webkit-scrollbar { display: none; }
        .console-strip {
          flex: 0 0 74px; display: flex; flex-direction: column; align-items: center; gap: 3px;
          padding: 4px 5px; background: #12151c; border: 1px solid #242936; border-radius: 8px;
          min-height: 0;
        }
        .console-strip.master-strip { flex: 0 0 78px; border-color: rgba(53,196,107,0.38); background: #111815; }
        .strip-btns { display: grid; grid-template-columns: 1fr 1fr; gap: 4px; width: 100%; flex-shrink: 0; }
        .strip-btns .mini-btn { padding: 3px 0; font-size: 10.5px; }
        .strip-badge {
          width: 100%; text-align: center; font-size: 9.5px; font-weight: 800; padding: 3px 2px;
          border-radius: 5px; background: rgba(53,196,107,0.16); color: var(--accent); letter-spacing: 0.5px;
          flex-shrink: 0;
        }
        .strip-pan-wrap { width: 100%; display: flex; flex-direction: column; align-items: center; gap: 1px; flex-shrink: 0; }
        .strip-submeta {
          font-size: 8.5px; line-height: 1; font-weight: 700; color: var(--muted);
          font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
          white-space: nowrap; overflow: hidden; text-overflow: ellipsis; max-width: 100%;
          flex-shrink: 0;
        }
        .strip-bus-pill {
          font-size: 8.5px; font-weight: 800; color: #b7c2d6; background: #1c202a;
          border: 1px solid #2b3140; border-radius: 4px; padding: 2px 5px;
          font-family: ui-monospace, SFMono-Regular, Menlo, monospace; flex-shrink: 0;
        }
        .vfader-well {
          position: relative; flex: 1; min-height: 105px; width: 100%;
          touch-action: pan-x; cursor: default; user-select: none;
        }
        .vfader-groove {
          position: absolute; left: 50%; top: 2px; bottom: 2px; width: 3px;
          transform: translateX(-50%); background: #090b0f; border-radius: 2px;
          box-shadow: inset 0 0 0 1px #1d222e; pointer-events: none;
        }
        .vfader-unity {
          position: absolute; left: 50%; width: 22px; height: 1px;
          transform: translateX(-50%); bottom: calc(0.8 * (100% - 22px) + 11px);
          background: rgba(255,255,255,0.22); pointer-events: none;
        }
        .vu-vbar {
          position: absolute; top: 2px; bottom: 2px; width: 4px; border-radius: 2px; overflow: hidden;
          background: linear-gradient(to top, #2ad468 0%, #35c46b 68%, #f5b923 86%, #f04854 100%);
          pointer-events: none;
        }
        .vu-vbar.left { left: 4px; }
        .vu-vbar.right { right: 4px; }
        .vu-vmask {
          position: absolute; inset: 0; background: #0c0e14;
          transform-origin: top center; transform: scaleY(1); will-change: transform;
        }
        .vfader-cap {
          position: absolute; left: 50%; width: 36px; height: 22px;
          transform: translateX(-50%);
          bottom: calc(var(--v, 0.8) * (100% - 22px));
          border-radius: 4px; pointer-events: auto; touch-action: none; cursor: ns-resize;
          background: linear-gradient(to bottom, #4a5162, #2d3340 55%, #20242e);
          border: 1px solid rgba(255,255,255,0.32);
          box-shadow: 0 2px 6px rgba(0,0,0,0.65);
          display: flex; align-items: center; justify-content: center;
        }
        .vfader-cap::after { content: ""; position: absolute; inset: -7px -5px; }
        .vfader-cap.grabbing {
          border-color: var(--blue);
          box-shadow: 0 0 0 2px rgba(58,160,255,0.35), 0 3px 10px rgba(0,0,0,0.8);
        }
        .vfader-cap-line { width: 26px; height: 2.5px; border-radius: 1px; background: #f3f5f8; pointer-events: none; }
        .vfader-cap.click .vfader-cap-line { background: #38b6ff; }
        .vfader-cap.guide .vfader-cap-line { background: #f5a623; }
        .vfader-cap.pad .vfader-cap-line { background: #35c46b; }
        .vfader-cap.master .vfader-cap-line { background: #42ef7f; }
        .vfader-cap.muted .vfader-cap-line { background: #646b7a; }
        .strip-name {
          width: 100%; text-align: center; font-size: 11px; font-weight: 800; color: var(--text);
          white-space: nowrap; overflow: hidden; text-overflow: ellipsis; flex-shrink: 0;
          padding-top: 0; line-height: 1.1;
        }

        /* Resizable Splitters (Desktop) */
        .splitter { display: none; align-items: center; justify-content: center; user-select: none; touch-action: none; }
        .splitter-grip { border-radius: 999px; background: #2c3342; transition: background 0.12s ease; }
        .splitter-v { cursor: col-resize; width: 10px; height: 100%; }
        .splitter-v .splitter-grip { width: 3px; height: 42px; }
        .splitter-h { cursor: row-resize; width: 100%; height: 10px; }
        .splitter-h .splitter-grip { width: 48px; height: 3px; }
        .splitter:hover .splitter-grip, .splitter.dragging .splitter-grip { background: var(--blue); }

        @media (max-width: 899px) {
          #mainUI { display: flex; flex-direction: column; gap: 10px; }
          .col-mixer .card { margin-bottom: 0; }
          .col-mixer.is-horizontal #mixerBody { height: 265px; }
          .col-mixer.is-collapsed #mixerBody { display: none !important; height: 0 !important; }
          .col-mixer.is-collapsed .mixer-topbar { margin-bottom: 0; }
        }

        @media (min-width: 900px) {
          body {
            padding: 8px 14px; max-width: 100%; height: 100vh; overflow: hidden;
            display: flex; flex-direction: column;
          }
          .header { margin-bottom: 6px; }
          #mainUI.desktop-grid {
            flex: 1; min-height: 0; display: grid; gap: 0; align-items: stretch;
          }
          #mainUI.desktop-grid.layout-side {
            grid-template-columns: var(--setlist-w, 250px) 10px minmax(340px, 1fr) 10px var(--mixer-w, 350px);
            grid-template-rows: minmax(0, 1fr);
            grid-template-areas: "setlist splitL center splitR mixer";
          }
          #mainUI.desktop-grid.layout-side.setlist-collapsed {
            grid-template-columns: 36px 10px minmax(340px, 1fr) 10px var(--mixer-w, 350px);
          }
          #mainUI.desktop-grid.layout-side.mixer-collapsed {
            grid-template-columns: var(--setlist-w, 250px) 10px minmax(340px, 1fr) 10px 36px;
          }
          #mainUI.desktop-grid.layout-side.setlist-collapsed.mixer-collapsed {
            grid-template-columns: 36px 10px minmax(340px, 1fr) 10px 36px;
          }
          #mainUI.desktop-grid.layout-side #splitterLeft { grid-area: splitL; display: flex; }
          #mainUI.desktop-grid.layout-side #splitterRight { grid-area: splitR; display: flex; }
          #mainUI.desktop-grid.layout-side #splitterBottom { display: none; }

          #mainUI.desktop-grid.layout-horizontal {
            grid-template-columns: var(--setlist-w, 250px) 10px minmax(360px, 1fr);
            grid-template-rows: auto 10px minmax(220px, 1fr);
            grid-template-areas:
              "setlist splitL center"
              "splitB splitB splitB"
              "mixer mixer mixer";
          }
          #mainUI.desktop-grid.layout-horizontal.setlist-collapsed {
            grid-template-columns: 36px 10px minmax(360px, 1fr);
          }
          #mainUI.desktop-grid.layout-horizontal.custom-dock-h {
            grid-template-rows: minmax(190px, 1fr) 10px var(--dock-h, 310px);
          }
          #mainUI.desktop-grid.layout-horizontal.mixer-collapsed,
          #mainUI.desktop-grid.layout-horizontal.custom-dock-h.mixer-collapsed {
            grid-template-rows: minmax(0, 1fr) 10px auto;
          }
          #mainUI.desktop-grid.layout-horizontal #splitterLeft { grid-area: splitL; display: flex; }
          #mainUI.desktop-grid.layout-horizontal #splitterRight { display: none; }
          #mainUI.desktop-grid.layout-horizontal #splitterBottom { grid-area: splitB; display: flex; }
          #mainUI.desktop-grid.setlist-collapsed #splitterLeft { display: none !important; }
          #mainUI.desktop-grid.layout-side.mixer-collapsed #splitterRight { display: none !important; }
          #mainUI.desktop-grid.layout-horizontal.mixer-collapsed #splitterBottom { display: none !important; }

          .collapsed-rail {
            width: 36px; height: 100%; flex-direction: column; justify-content: flex-start;
            padding: 10px 4px; gap: 10px;
          }
          .collapsed-rail-label {
            writing-mode: vertical-rl; transform: rotate(180deg);
          }
          .col-mixer.is-collapsed .mixer-topbar { margin-bottom: 0; }
          .col-mixer.is-horizontal.is-collapsed .card { height: auto; }
          .col-mixer.is-horizontal .card { padding: 7px 10px; }
          .col-mixer.is-horizontal .mixer-topbar { margin-bottom: 5px; }

          .col-setlist { grid-area: setlist; min-height: 0; }
          #mainUI.desktop-grid.layout-horizontal .col-setlist { position: relative; min-height: 0; }
          #mainUI.desktop-grid.layout-horizontal .col-setlist > #setlistExpandedCard,
          #mainUI.desktop-grid.layout-horizontal .col-setlist > #setlistCollapsedRail {
            position: absolute; inset: 0;
          }
          .col-center {
            grid-area: center; min-height: 0; overflow-y: auto;
            display: flex; flex-direction: column; gap: 6px;
          }
          #mainUI.desktop-grid.layout-side .col-setlist,
          #mainUI.desktop-grid.layout-side .col-center,
          #mainUI.desktop-grid.layout-side .col-mixer,
          #mainUI.desktop-grid.layout-horizontal .col-setlist,
          #mainUI.desktop-grid.layout-horizontal .col-mixer { height: 100%; }
          .col-mixer { grid-area: mixer; min-height: 0; }
          .col-setlist .card, .col-mixer .card {
            height: 100%; display: flex; flex-direction: column; margin-bottom: 0;
          }
          .col-center .card { margin-bottom: 0; padding: 7px 10px; flex-shrink: 0; }
          #waveformCanvas { height: 44px; }
          .sections-head { margin-bottom: 4px; }
          #setlist {
            flex: 1; overflow-y: auto; min-height: 0;
            scrollbar-width: none; -ms-overflow-style: none;
          }
          #setlist::-webkit-scrollbar { display: none; }
          #mixerBody {
            flex: 1; overflow-y: auto; min-height: 0;
            scrollbar-width: none; -ms-overflow-style: none;
          }
          #mixerBody::-webkit-scrollbar { display: none; }
          .col-mixer.is-horizontal #mixerBody { overflow: hidden; display: flex; }

          /* Single-row horizontally scrollable Sections strip in Horizontal Mode (no scrollbar) */
          #mainUI.desktop-grid.layout-horizontal .sections-grid {
            flex-wrap: nowrap;
            overflow-x: auto;
            overflow-y: hidden;
            scroll-behavior: smooth;
            scrollbar-width: none;
            -ms-overflow-style: none;
          }
          #mainUI.desktop-grid.layout-horizontal .sections-grid::-webkit-scrollbar { display: none; }
          #mainUI.desktop-grid.layout-horizontal .sec-btn { flex: 0 0 auto; white-space: nowrap; }

          /* Compact Single-Row Transport on Desktop */
          .transport {
            grid-template-columns: repeat(12, 1fr); gap: 6px; margin-top: 5px;
          }
          .transport button { padding: 6px 4px; font-size: 12px; white-space: nowrap; }
          .transport button.play { grid-column: span 2; }
          .transport button.span2 { grid-column: span 2; }

          /* Single-row Alphabetical Pad Grid on Desktop (maximizes Horizontal Mixer height) */
          .keys-grid { grid-template-columns: repeat(12, 1fr); gap: 5px; margin-bottom: 5px; }
          .key-btn { padding: 5px 2px; font-size: 12px; }
          .sec-btn { padding: 4px 8px; font-size: 11.5px; }
          .track-row { grid-template-columns: 74px 1fr 26px 26px; gap: 6px; }
          .pan-subrow { grid-template-columns: 74px 26px 1fr 34px; }
          .setlist-item { padding: 7px 8px; font-size: 12px; }
        }

        /* Full-Page Offline Overlay */
        .offline-overlay {
          position: fixed;
          inset: 0;
          z-index: 980;
          background: rgba(24, 26, 30, 0.72);
          backdrop-filter: blur(2.5px) grayscale(40%);
          -webkit-backdrop-filter: blur(2.5px) grayscale(40%);
          display: flex;
          align-items: center;
          justify-content: center;
          padding: 16px;
          opacity: 0;
          pointer-events: none;
          transition: opacity 180ms ease;
        }
        .offline-overlay.visible {
          opacity: 1;
          pointer-events: auto;
        }
        .offline-card {
          width: 340px;
          max-width: calc(100% - 32px);
          background: #1C1E22;
          border: 1px solid rgba(255, 255, 255, 0.14);
          border-radius: 10px;
          box-shadow: 0 20px 50px rgba(0, 0, 0, 0.65);
          padding: 24px 22px 20px;
          display: flex;
          flex-direction: column;
          align-items: center;
          text-align: center;
          gap: 12px;
          transform: translateY(6px) scale(0.985);
          transition: transform 180ms ease;
        }
        .offline-overlay.visible .offline-card {
          transform: translateY(0) scale(1);
        }
        .offline-icon {
          width: 48px;
          height: 48px;
          border-radius: 50%;
          background: rgba(240, 72, 84, 0.14);
          border: 1px solid rgba(240, 72, 84, 0.28);
          display: flex;
          align-items: center;
          justify-content: center;
          color: #F04854;
        }
        .offline-title {
          font-size: 16px;
          font-weight: 700;
          color: #FFFFFF;
          letter-spacing: -0.01em;
        }
        .offline-desc {
          font-size: 12.5px;
          line-height: 1.48;
          color: #A0A7B4;
        }
        .offline-footer {
          width: 100%;
          margin-top: 6px;
          padding-top: 14px;
          border-top: 1px solid rgba(255, 255, 255, 0.08);
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 10px;
        }
        .retry-status {
          display: inline-flex;
          align-items: center;
          gap: 8px;
          font-size: 12px;
          color: #C7CCD4;
          font-weight: 500;
        }
        .pulse-dot {
          width: 8px;
          height: 8px;
          border-radius: 50%;
          background: #F04854;
          box-shadow: 0 0 0 0 rgba(240, 72, 84, 0.7);
          animation: pbPulse 1.5s infinite ease-out;
        }
        @keyframes pbPulse {
          0% { box-shadow: 0 0 0 0 rgba(240, 72, 84, 0.65); }
          70% { box-shadow: 0 0 0 7px rgba(240, 72, 84, 0); }
          100% { box-shadow: 0 0 0 0 rgba(240, 72, 84, 0); }
        }
        .retry-btn {
          padding: 6px 12px;
          border-radius: 6px;
          background: #2A2D34;
          border: 1px solid rgba(255, 255, 255, 0.14);
          color: #FFFFFF;
          font-size: 12px;
          font-weight: 600;
          cursor: pointer;
          transition: background 120ms ease;
        }
        .retry-btn:hover { background: #343842; }
      </style>
    </head>
    <body>
      <div class="header">
        <div class="brand">PEANUTBUTTER REMOTE</div>
        <div class="header-right">
          <select id="viewModeSelect" class="timeline-select" aria-label="Remote Layout" title="Switch layout">
            <option value="console">Console</option>
            <option value="classic" selected>Classic</option>
            <option value="simple">Simple</option>
          </select>
          <select id="timelineModeSelect" class="timeline-select" title="Timeline display mode">
            <option value="waveform">Waveform</option>
            <option value="progress">Progress Bar</option>
            <option value="none">None</option>
          </select>
          <div id="conn" class="badge">Connecting...</div>
        </div>
      </div>

      <div id="authCard" class="card" style="display:none;">
        <div class="section-title">Password Required</div>
        <input id="pwInput" type="password" placeholder="Enter remote password..." />
        <button id="unlockBtn" class="play" style="width:100%;">Unlock Remote</button>
        <div id="authErr" style="color:#ff7a84;font-size:12px;margin-top:8px;"></div>
      </div>

      <div id="mainUI" class="desktop-grid layout-side">
        <div class="col-setlist">
          <div id="setlistExpandedCard" class="card">
            <div class="card-head-row" style="margin-bottom:6px;flex-shrink:0;">
              <div class="card-head-left">
                <div class="section-title" style="margin:0;">Setlist</div>
                <span id="setlistCountPill" class="summary-pill">0</span>
              </div>
              <button id="setlistCollapseBtn" type="button" class="collapse-btn" title="Collapse Setlist" aria-label="Collapse Setlist">&#9666;</button>
            </div>
            <div id="setlist"></div>
          </div>
          <button id="setlistCollapsedRail" type="button" class="collapsed-rail is-hidden" title="Expand Setlist" aria-label="Expand Setlist">
            <span class="collapsed-rail-chev">&#9656;</span>
            <span id="setlistRailLabel" class="collapsed-rail-label">SETLIST &bull; 0</span>
          </button>
        </div>

        <div id="splitterLeft" class="splitter splitter-v" title="Drag to resize • Double-click to reset">
          <div class="splitter-grip"></div>
        </div>

        <div class="col-center">
          <div class="card">
            <div class="song-head">
              <div class="song-title-wrap">
                <h1 id="songTitle" class="song-title">No Song Loaded</h1>
                <span id="songArtist" class="song-artist"></span>
              </div>
              <div id="songMeta" class="song-meta">-- BPM • Key -- • 0:00 / 0:00</div>
            </div>
            <div class="transport">
              <button id="playBtn" class="play">PLAY</button>
              <button id="rtzBtn">RTZ</button>
              <button id="fadeBtn" class="fade">FADE</button>
              <button id="prevSongBtn" class="span2">Prev Song</button>
              <button id="nextSongBtn" class="span2">Next Song</button>
              <button id="loop1xBtn" class="span2">Loop 1x</button>
              <button id="loopInfBtn" class="span2">Loop Infinite</button>
            </div>
          </div>

          <div id="timelineCard" class="card timeline-card">
            <div class="card-head-row" style="margin-bottom:5px;">
              <div class="card-head-left">
                <div class="section-title" style="margin:0;">Timeline</div>
                <span id="waveHint" style="font-size:11px;color:var(--muted);white-space:nowrap;">Tap to seek</span>
              </div>
              <div style="display:flex;align-items:center;gap:6px;flex-shrink:0;">
                <span id="timelineSummaryPill" class="summary-pill timeline-mono">-0:00</span>
                <button id="timelineCollapseBtn" type="button" class="collapse-btn" title="Collapse/Expand Timeline" aria-label="Toggle Timeline">&#9662;</button>
              </div>
            </div>
            <div id="timelineBody">
              <div id="waveformWrap">
                <canvas id="waveformCanvas"></canvas>
              </div>
              <div id="progressWrap" style="display:none;">
                <div class="timeline-meta timeline-mono">
                  <span id="progElapsed">0:00</span>
                  <span id="progSecName" style="font-family:inherit;font-weight:700;color:var(--blue);"></span>
                  <span id="progRem">-0:00</span>
                </div>
                <div id="progressBarTrack" class="prog-track">
                  <div id="progressTicks" class="prog-ticks"></div>
                  <div id="progressBarFill" class="prog-fill"></div>
                  <div id="progressNeedle" class="prog-needle"></div>
                </div>
              </div>
            </div>
          </div>

          <div id="sectionsCard" class="card">
            <div id="sectionsHeadRow" class="sections-head">
              <div class="card-head-left">
                <div class="section-title" style="margin:0;">Sections</div>
                <div id="activeSecLabel" class="active-sec-pill"></div>
              </div>
              <button id="sectionsCollapseBtn" type="button" class="collapse-btn" title="Collapse/Expand Sections" aria-label="Toggle Sections">&#9662;</button>
            </div>
            <div id="sections" class="sections-grid"></div>
          </div>

          <div id="padCard" class="card">
            <div id="padHeadRow" class="card-head-row" style="margin-bottom:7px;">
              <div class="card-head-left" style="flex:1;">
                <div class="section-title" style="margin:0;flex-shrink:0;">Pad</div>
                <select id="padPackSelect" class="pad-select"></select>
                <span id="padSummaryPill" class="summary-pill is-hidden">-- &bull; OFF</span>
              </div>
              <div style="display:flex;align-items:center;gap:6px;flex-shrink:0;">
                <div id="padExpandedActions" class="pad-actions">
                  <button id="padLinkBtn" class="pad-link">LINK</button>
                  <button id="padFireBtn" class="pad-fire">PAD</button>
                </div>
                <button id="padCollapseBtn" type="button" class="collapse-btn" title="Collapse/Expand Pad" aria-label="Toggle Pad">&#9662;</button>
              </div>
            </div>
            <div id="padCollapsibleBody">
              <div id="padKeys" class="keys-grid"></div>
              <div class="pad-bottom-row">
                <div class="pad-vol-group">
                  <span class="pad-sub-label">VOL</span>
                  <div class="fader-meter-col" style="flex:1;">
                    <div id="padVolSlot"></div>
                    <div class="vu-hpair">
                      <div class="vu-hbar"><div id="padMeterL" class="vu-hmask"></div></div>
                      <div class="vu-hbar"><div id="padMeterR" class="vu-hmask"></div></div>
                    </div>
                  </div>
                </div>
                <div class="pad-pan-group">
                  <span class="pad-sub-label">PAN</span>
                  <div id="padPanSlot" style="flex:1;"></div>
                  <div id="padPanVal" class="pan-val">C</div>
                </div>
                <div class="pad-ms-group">
                  <button id="padMuteBtn" class="mini-btn">M</button>
                  <button id="padSoloBtn" class="mini-btn">S</button>
                </div>
              </div>
            </div>
          </div>
        </div>

        <div id="splitterRight" class="splitter splitter-v" title="Drag to resize • Double-click to reset">
          <div class="splitter-grip"></div>
        </div>

        <div id="splitterBottom" class="splitter splitter-h" title="Drag to resize • Double-click to reset">
          <div class="splitter-grip"></div>
        </div>

        <div id="colMixer" class="col-mixer">
          <div id="mixerExpandedCard" class="card">
            <div class="mixer-topbar">
              <div id="mixerTabsWrap" class="seg-tabs">
                <button id="mixerTabTracks" class="seg-tab active">Tracks</button>
                <button id="mixerTabBuses" class="seg-tab">Buses</button>
              </div>
              <div id="mixerCollapsedSummary" class="card-head-left is-hidden">
                <div class="section-title" style="margin:0;">Mixer</div>
                <span id="mixerCountPill" class="summary-pill">0</span>
                <span id="mixerMasterSummaryPill" class="summary-pill" style="color:var(--accent);">Master 0.0 dB</span>
              </div>
              <div class="mixer-top-right">
                <span id="mixerHintTxt" class="hint-txt">drag cap (dbl-tap 0 dB)</span>
                <button id="mixerLayoutBtn" class="layout-btn">Horizontal</button>
                <button id="mixerCollapseBtn" type="button" class="collapse-btn" title="Collapse/Expand Mixer" aria-label="Toggle Mixer">&#9656;</button>
              </div>
            </div>
            <div id="sideMasterRow" class="track-row" style="padding-bottom:7px;border-bottom:1px solid #222631;margin-bottom:4px;flex-shrink:0;">
              <div class="track-name">MASTER</div>
              <div class="fader-meter-col">
                <div id="masterVolSlot"></div>
                <div class="vu-hpair">
                  <div class="vu-hbar"><div id="masterMeterL" class="vu-hmask"></div></div>
                  <div class="vu-hbar"><div id="masterMeterR" class="vu-hmask"></div></div>
                </div>
              </div>
              <div></div><div></div>
            </div>
            <div id="mixerBody">
              <div id="tracks"></div>
            </div>
          </div>
          <button id="mixerCollapsedRail" type="button" class="collapsed-rail is-hidden" title="Expand Mixer" aria-label="Expand Mixer">
            <span class="collapsed-rail-chev">&#9666;</span>
            <span id="mixerRailLabel" class="collapsed-rail-label">MIXER &bull; 0</span>
          </button>
        </div>
      </div>

      <div id="offlineOverlay" class="offline-overlay" role="alert" aria-live="assertive">
        <div class="offline-card">
          <div id="offlineIconHost" class="offline-icon"></div>
          <div class="offline-title">PeanutButter Remote is Offline</div>
          <div class="offline-desc">Connection to PeanutButter was lost. Make sure PeanutButter is running on the host Mac.</div>
          <div class="offline-footer">
            <span class="retry-status">
              <span class="pulse-dot"></span>
              <span id="offlineStatusText">Attempting to reconnect...</span>
            </span>
            <button id="offlineRetryBtn" type="button" class="retry-btn">Retry Now</button>
          </div>
        </div>
      </div>

      <script nonce="\(cspNonce)">
        try {
          if (location.search.includes("view=classic")) {
            localStorage.setItem("pb_remote_view_mode", "classic");
          }
        } catch (_) {}
        let isIntentionalUnload = false;
        let offlineShowTimer = null;
        let retryTimer = null;
        const offlineOverlayEl = document.getElementById("offlineOverlay");
        const offlineIconHostEl = document.getElementById("offlineIconHost");
        const offlineStatusTextEl = document.getElementById("offlineStatusText");
        const offlineRetryBtnEl = document.getElementById("offlineRetryBtn");
        if (offlineIconHostEl) {
          const svgNS = "http://www.w3.org/2000/svg";
          const mk = (tag, attrs) => {
            const el = document.createElementNS(svgNS, tag);
            for (const k of Object.keys(attrs || {})) el.setAttribute(k, String(attrs[k]));
            return el;
          };
          const s = mk("svg", { width: 24, height: 24, viewBox: "0 0 24 24", fill: "none", stroke: "currentColor", "stroke-width": 2, "stroke-linecap": "round", "stroke-linejoin": "round" });
          s.appendChild(mk("line", { x1: 2, y1: 2, x2: 22, y2: 22 }));
          s.appendChild(mk("path", { d: "M8.5 16.5a5 5 0 0 1 7 0" }));
          s.appendChild(mk("path", { d: "M5 12.55a10.94 10.94 0 0 1 5.17-2.39" }));
          s.appendChild(mk("path", { d: "M16.72 11.06A10.94 10.94 0 0 1 19 12.55" }));
          s.appendChild(mk("path", { d: "M1.42 9a15.91 15.91 0 0 1 4.7-2.88" }));
          s.appendChild(mk("path", { d: "M10.71 5.05A16 16 0 0 1 22.58 9" }));
          s.appendChild(mk("circle", { cx: 12, cy: 20, r: 1, fill: "currentColor", stroke: "none" }));
          offlineIconHostEl.replaceChildren(s);
        }
        const viewModeSel = document.getElementById("viewModeSelect");
        if (viewModeSel) {
          viewModeSel.value = "classic";
          viewModeSel.addEventListener("change", (ev) => {
            const next = ev.target.value;
            try { localStorage.setItem("pb_remote_view_mode", next); } catch (_) {}
            if (next === "console" || next === "simple") {
              isIntentionalUnload = true;
              if (offlineShowTimer) { clearTimeout(offlineShowTimer); offlineShowTimer = null; }
              if (retryTimer) { clearTimeout(retryTimer); retryTimer = null; }
              location.replace("/?view=" + next);
            }
          });
        }
        if (offlineRetryBtnEl) {
          offlineRetryBtnEl.addEventListener("click", () => {
            if (offlineStatusTextEl) offlineStatusTextEl.textContent = "Checking connection...";
            if (retryTimer) { clearTimeout(retryTimer); retryTimer = null; }
            if (ws) {
              const prev = ws;
              ws = null;
              try { prev.close(); } catch (_) {}
            }
            connect();
          });
        }
        window.addEventListener("beforeunload", () => {
          isIntentionalUnload = true;
          if (offlineShowTimer) { clearTimeout(offlineShowTimer); offlineShowTimer = null; }
          if (retryTimer) { clearTimeout(retryTimer); retryTimer = null; }
        });
        let ws;
        let lastState = null;
        let lastMeters = null;
        let lastWaveform = { version: -1, duration: 0, peaks: [] };
        let playheadBaseTime = 0;
        let playheadBasePerf = performance.now();
        let rafId = null;

        let activeSlider = null;
        let lastSliderAt = 0;
        let renderedMixerKey = "";
        let lastPackIdsKey = "";
        let lastActiveSectionKey = "";
        let defaultFaderLevel = 0.80;
        let tapState = {};
        let consoleMasterEntry = null;
        let masterHFader = null;
        let padVolHFader = null;
        let padPanHFader = null;
        const trackDomById = new Map();
        const busDomById = new Map();
        const PAD_KEYS = ["A", "Bb", "B", "C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab"];

        let mixerTab = loadPref("pb_remote_mixer_tab", "tracks");
        if (mixerTab !== "tracks" && mixerTab !== "buses") mixerTab = "tracks";
        let mixerLayout = loadPref("pb_remote_mixer_layout", "side");
        if (mixerLayout !== "side" && mixerLayout !== "horizontal") mixerLayout = "side";
        let timelineMode = loadPref("pb_remote_timeline_mode", "waveform");
        if (timelineMode !== "waveform" && timelineMode !== "progress" && timelineMode !== "none") timelineMode = "waveform";

        const COLLAPSED_DEFAULTS = { setlist: false, timeline: false, sections: false, pad: false, mixer: false };
        let collapsed = Object.assign({}, COLLAPSED_DEFAULTS);
        try {
          const parsedCol = JSON.parse(loadPref("pb_remote_classic_collapsed", "{}"));
          if (parsedCol && typeof parsedCol === "object") {
            for (const k of Object.keys(COLLAPSED_DEFAULTS)) {
              collapsed[k] = Boolean(parsedCol[k]);
            }
          }
        } catch (_) {}
        function saveCollapsedState() {
          savePref("pb_remote_classic_collapsed", JSON.stringify(collapsed));
        }
        function toggleCollapsed(key) {
          collapsed[key] = !collapsed[key];
          saveCollapsedState();
          syncCollapseChrome();
        }
        function syncCollapseChrome() {
          const main = document.getElementById("mainUI");
          const colMixer = document.getElementById("colMixer");
          const isHoriz = (mixerLayout === "horizontal");
          const isDesktop = window.innerWidth >= 900;

          if (main) {
            main.classList.toggle("setlist-collapsed", collapsed.setlist);
            main.classList.toggle("mixer-collapsed", collapsed.mixer);
          }
          document.getElementById("setlistExpandedCard").classList.toggle("is-hidden", collapsed.setlist);
          document.getElementById("setlistCollapsedRail").classList.toggle("is-hidden", !collapsed.setlist);

          const tlBody = document.getElementById("timelineBody");
          const tlBtn = document.getElementById("timelineCollapseBtn");
          const tlRow = tlBtn ? tlBtn.closest(".card-head-row") : null;
          const waveHintEl = document.getElementById("waveHint");
          if (tlBody) tlBody.classList.toggle("is-hidden", collapsed.timeline);
          if (tlBtn) tlBtn.textContent = collapsed.timeline ? "▸" : "▾";
          if (tlRow) tlRow.style.marginBottom = collapsed.timeline ? "0" : "5px";
          if (waveHintEl) waveHintEl.classList.toggle("is-hidden", collapsed.timeline || timelineMode !== "waveform");

          const secBody = document.getElementById("sections");
          const secBtn = document.getElementById("sectionsCollapseBtn");
          const secHead = document.getElementById("sectionsHeadRow");
          if (secBody) secBody.classList.toggle("is-hidden", collapsed.sections);
          if (secBtn) secBtn.textContent = collapsed.sections ? "▸" : "▾";
          if (secHead) secHead.style.marginBottom = collapsed.sections ? "0" : "4px";

          const padBody = document.getElementById("padCollapsibleBody");
          const padBtn = document.getElementById("padCollapseBtn");
          const padHead = document.getElementById("padHeadRow");
          const padPackEl = document.getElementById("padPackSelect");
          const padActionsEl = document.getElementById("padExpandedActions");
          const padSumEl = document.getElementById("padSummaryPill");
          if (padBody) padBody.classList.toggle("is-hidden", collapsed.pad);
          if (padPackEl) padPackEl.classList.toggle("is-hidden", collapsed.pad);
          if (padActionsEl) padActionsEl.classList.toggle("is-hidden", collapsed.pad);
          if (padSumEl) padSumEl.classList.toggle("is-hidden", !collapsed.pad);
          if (padBtn) padBtn.textContent = collapsed.pad ? "▸" : "▾";
          if (padHead) padHead.style.marginBottom = collapsed.pad ? "0" : "5px";

          const useMixerRail = collapsed.mixer && !isHoriz && isDesktop;
          document.getElementById("mixerExpandedCard").classList.toggle("is-hidden", useMixerRail);
          document.getElementById("mixerCollapsedRail").classList.toggle("is-hidden", !useMixerRail);
          if (colMixer) colMixer.classList.toggle("is-collapsed", collapsed.mixer);

          const showBarSummary = collapsed.mixer && !useMixerRail;
          document.getElementById("mixerCollapsedSummary").classList.toggle("is-hidden", !showBarSummary);
          document.getElementById("mixerTabsWrap").classList.toggle("is-hidden", showBarSummary);
          document.getElementById("mixerHintTxt").classList.toggle("is-hidden", showBarSummary);
          document.getElementById("mixerBody").classList.toggle("is-hidden", collapsed.mixer);
          document.getElementById("sideMasterRow").style.display = (isHoriz || collapsed.mixer) ? "none" : "";

          const mixBtn = document.getElementById("mixerCollapseBtn");
          if (mixBtn) {
            mixBtn.textContent = isHoriz
              ? (collapsed.mixer ? "▴" : "▾")
              : (isDesktop ? "▸" : (collapsed.mixer ? "▸" : "▾"));
          }

          if (timelineMode === "waveform" && !collapsed.timeline) {
            requestAnimationFrame(() => drawWaveform(currentDisplayTime()));
          }
        }

        const DEFAULT_SETLIST_W = 250;
        const DEFAULT_MIXER_W = 350;
        const DEFAULT_DOCK_H = 310;

        function loadPref(key, fallback) {
          try {
            const v = localStorage.getItem(key);
            return v === null ? fallback : v;
          } catch (_) {
            return fallback;
          }
        }
        function savePref(key, val) {
          try { localStorage.setItem(key, String(val)); } catch (_) {}
        }
        function removePref(key) {
          try { localStorage.removeItem(key); } catch (_) {}
        }

        function applyLayoutPrefs() {
          const root = document.documentElement;
          const sw = parseInt(loadPref("pb_remote_setlist_w", String(DEFAULT_SETLIST_W)), 10);
          const mw = parseInt(loadPref("pb_remote_mixer_w", String(DEFAULT_MIXER_W)), 10);
          const dhRaw = loadPref("pb_remote_dock_h", "");
          const dh = parseInt(dhRaw, 10);
          root.style.setProperty("--setlist-w", (isFinite(sw) ? Math.max(180, Math.min(540, sw)) : DEFAULT_SETLIST_W) + "px");
          root.style.setProperty("--mixer-w", (isFinite(mw) ? Math.max(260, Math.min(680, mw)) : DEFAULT_MIXER_W) + "px");
          const main = document.getElementById("mainUI");
          if (dhRaw !== "" && isFinite(dh)) {
            root.style.setProperty("--dock-h", Math.max(200, Math.min(560, dh)) + "px");
            main.classList.add("custom-dock-h");
          } else {
            root.style.setProperty("--dock-h", DEFAULT_DOCK_H + "px");
            main.classList.remove("custom-dock-h");
          }
        }

        function syncMixerChrome() {
          const main = document.getElementById("mainUI");
          const colMixer = document.getElementById("colMixer");
          const tabTracks = document.getElementById("mixerTabTracks");
          const tabBuses = document.getElementById("mixerTabBuses");
          const layoutBtn = document.getElementById("mixerLayoutBtn");
          const sideMaster = document.getElementById("sideMasterRow");

          const isHoriz = (mixerLayout === "horizontal");
          main.classList.toggle("layout-horizontal", isHoriz);
          main.classList.toggle("layout-side", !isHoriz);
          colMixer.classList.toggle("is-horizontal", isHoriz);
          sideMaster.style.display = isHoriz ? "none" : "";

          tabTracks.className = "seg-tab" + (mixerTab === "tracks" ? " active" : "");
          tabBuses.className = "seg-tab" + (mixerTab === "buses" ? " active" : "");
          layoutBtn.className = "layout-btn" + (isHoriz ? " active" : "");
          layoutBtn.textContent = isHoriz ? "Side View" : "Horizontal";
        }

        function syncTimelineChrome() {
          const card = document.getElementById("timelineCard");
          const waveWrap = document.getElementById("waveformWrap");
          const progWrap = document.getElementById("progressWrap");
          const sel = document.getElementById("timelineModeSelect");
          if (sel) sel.value = timelineMode;
          if (timelineMode === "none") {
            card.style.display = "none";
          } else {
            card.style.display = "";
            waveWrap.style.display = (timelineMode === "waveform") ? "" : "none";
            progWrap.style.display = (timelineMode === "progress") ? "" : "none";
            const waveHintEl = document.getElementById("waveHint");
            if (waveHintEl) waveHintEl.classList.toggle("is-hidden", collapsed.timeline || timelineMode !== "waveform");
            if (timelineMode === "waveform") {
              requestAnimationFrame(() => drawWaveform(currentDisplayTime()));
            } else {
              if (lastState) renderProgressSections(lastState);
              updateProgressUI(currentDisplayTime());
            }
          }
        }

        function fmt(t) {
          t = Math.max(0, Math.floor(t || 0));
          return Math.floor(t / 60) + ":" + String(t % 60).padStart(2, "0");
        }
        function fmtBpm(v) {
          const n = Number(v);
          if (!Number.isFinite(n) || n <= 0) return "0";
          const rounded = Math.round(n * 100) / 100;
          return Number.isInteger(rounded) ? String(rounded) : rounded.toFixed(2).replace(/0$/, "");
        }
        function fmtPan(p) {
          const n = Math.round((p || 0) * 100);
          if (Math.abs(n) < 3) return "C";
          return (n < 0 ? "L" : "R") + Math.abs(n);
        }
        function fmtLevelPct(v) {
          const val = Math.max(0, Math.min(1, v || 0));
          if (val <= 0.01) return "-inf";
          if (Math.abs(val - 0.80) < 0.015) return "0.0 dB";
          return Math.round(val * 100) + "%";
        }
        function throttledSlider(id, fn) {
          const now = Date.now();
          if (now - lastSliderAt >= 35) {
            lastSliderAt = now;
            fn();
          }
        }
        function sendCmd(obj) {
          if (ws && ws.readyState === 1) ws.send(JSON.stringify(obj));
        }
        function submitAuth() {
          const pw = document.getElementById("pwInput").value || "";
          sendCmd({ type: "auth", password: pw });
        }
        function normKey(k) {
          const map = { "C#":"Db", "D#":"Eb", "F#":"Gb", "G#":"Ab", "A#":"Bb" };
          return map[k] || k;
        }
        function makeHVuPair() {
          const wrap = document.createElement("div");
          wrap.className = "vu-hpair";
          const barL = document.createElement("div");
          barL.className = "vu-hbar";
          const maskL = document.createElement("div");
          maskL.className = "vu-hmask";
          barL.appendChild(maskL);
          const barR = document.createElement("div");
          barR.className = "vu-hbar";
          const maskR = document.createElement("div");
          maskR.className = "vu-hmask";
          barR.appendChild(maskR);
          wrap.appendChild(barL);
          wrap.appendChild(barR);
          return { wrap, maskL, maskR };
        }
        function setHMask(el, pct) {
          if (!el) return;
          const p = Math.max(0, Math.min(100, pct || 0));
          el.style.transform = "scaleX(" + ((100 - p) / 100).toFixed(3) + ")";
        }
        function setVMask(el, pct) {
          if (!el) return;
          const p = Math.max(0, Math.min(100, pct || 0));
          el.style.transform = "scaleY(" + ((100 - p) / 100).toFixed(3) + ")";
        }

        // Cap-only relative horizontal fader (volume or pan) to eliminate accidental level changes
        function createHorizontalFader(opts) {
          const min = typeof opts.min === "number" ? opts.min : 0;
          const max = typeof opts.max === "number" ? opts.max : 1;
          const isBipolar = !!opts.bipolar;
          const capWidth = opts.compactPan ? 11 : (isBipolar ? 13 : 16);

          const well = document.createElement("div");
          well.className = "hfader-well" + (opts.extraClass ? " " + opts.extraClass : "");
          if (opts.id) well.id = opts.id;

          const track = document.createElement("div");
          track.className = "hfader-track";
          const fill = document.createElement("div");
          fill.className = "hfader-fill";
          track.appendChild(fill);

          if (!isBipolar) {
            const tick = document.createElement("div");
            tick.className = "hfader-tick";
            tick.style.left = "80%";
            track.appendChild(tick);
          } else {
            const centerTick = document.createElement("div");
            centerTick.className = "hfader-tick";
            centerTick.style.left = "50%";
            track.appendChild(centerTick);
          }

          const cap = document.createElement("div");
          cap.className = "hfader-cap";
          const capLine = document.createElement("div");
          capLine.className = "hfader-cap-line";
          cap.appendChild(capLine);

          well.appendChild(track);
          well.appendChild(cap);

          let currentVal = typeof opts.initialValue === "number" ? opts.initialValue : (isBipolar ? 0 : 0.8);

          function setValue(val) {
            const clamped = Math.max(min, Math.min(max, val || 0));
            currentVal = clamped;
            const norm = (clamped - min) / (max - min);
            cap.style.setProperty("--p", String(norm));
            if (isBipolar) {
              const leftPct = Math.min(0.5, norm) * 100;
              const widthPct = Math.abs(norm - 0.5) * 100;
              fill.style.left = leftPct.toFixed(2) + "%";
              fill.style.width = widthPct.toFixed(2) + "%";
            } else {
              fill.style.left = "0%";
              fill.style.width = (norm * 100).toFixed(2) + "%";
            }
            if (opts.onUiUpdate) opts.onUiUpdate(clamped);
          }
          setValue(currentVal);

          let drag = null;
          cap.addEventListener("pointerdown", (ev) => {
            ev.preventDefault();
            ev.stopPropagation();
            try { cap.setPointerCapture(ev.pointerId); } catch (_) {}
            activeSlider = opts.sliderKey;
            cap.classList.add("grabbing");
            drag = { pointerId: ev.pointerId, startX: ev.clientX, startVal: currentVal, hasMoved: false };
          });
          cap.addEventListener("pointermove", (ev) => {
            if (!drag || drag.pointerId !== ev.pointerId) return;
            const dx = ev.clientX - drag.startX;
            if (!drag.hasMoved) {
              if (Math.abs(dx) < 4) return;
              drag.hasMoved = true;
            }
            const rect = well.getBoundingClientRect();
            const travel = Math.max(12, rect.width - capWidth);
            const raw = drag.startVal + (dx / travel) * (max - min);
            const step = isBipolar ? 0.02 : 0.005;
            const snapped = Math.max(min, Math.min(max, Math.round(raw / step) * step));
            setValue(snapped);
            throttledSlider(opts.sliderKey, () => opts.onInput(snapped));
          });
          cap.addEventListener("pointerup", (ev) => {
            if (!drag || drag.pointerId !== ev.pointerId) return;
            const moved = drag.hasMoved;
            drag = null;
            cap.classList.remove("grabbing");
            activeSlider = null;
            if (!moved) {
              const prevTap = (tapState[opts.sliderKey] && tapState[opts.sliderKey].lastTap) || 0;
              const now = Date.now();
              if (now - prevTap < 340) {
                tapState[opts.sliderKey] = { lastTap: 0 };
                setValue(opts.resetValue);
                opts.onReset();
              } else {
                tapState[opts.sliderKey] = { lastTap: now };
              }
              return;
            }
            opts.onCommit(currentVal);
          });
          cap.addEventListener("pointercancel", () => {
            const moved = drag && drag.hasMoved;
            drag = null;
            cap.classList.remove("grabbing");
            activeSlider = null;
            if (moved && opts.onCancel) opts.onCancel();
          });

          return { well, cap, setValue, getValue: () => currentVal };
        }

        // Cap-only relative vertical fader for Horizontal Console Mode
        function createVerticalFaderWell(opts) {
          const well = document.createElement("div");
          well.className = "vfader-well";
          const groove = document.createElement("div");
          groove.className = "vfader-groove";
          const unity = document.createElement("div");
          unity.className = "vfader-unity";

          const barL = document.createElement("div");
          barL.className = "vu-vbar left";
          const vuMaskL = document.createElement("div");
          vuMaskL.className = "vu-vmask";
          barL.appendChild(vuMaskL);

          const barR = document.createElement("div");
          barR.className = "vu-vbar right";
          const vuMaskR = document.createElement("div");
          vuMaskR.className = "vu-vmask";
          barR.appendChild(vuMaskR);

          const cap = document.createElement("div");
          cap.className = "vfader-cap" + (opts.capClass ? " " + opts.capClass : "");
          const capLine = document.createElement("div");
          capLine.className = "vfader-cap-line";
          cap.appendChild(capLine);

          well.appendChild(groove);
          well.appendChild(unity);
          well.appendChild(barL);
          well.appendChild(barR);
          well.appendChild(cap);

          let currentVal = typeof opts.initialValue === "number" ? opts.initialValue : 0.8;

          function setValue(val) {
            const v = Math.max(0, Math.min(1, val || 0));
            currentVal = v;
            cap.style.setProperty("--v", String(v));
            if (opts.onUiUpdate) opts.onUiUpdate(v);
          }
          setValue(currentVal);

          let drag = null;
          cap.addEventListener("pointerdown", (ev) => {
            ev.preventDefault();
            ev.stopPropagation();
            try { cap.setPointerCapture(ev.pointerId); } catch (_) {}
            activeSlider = opts.sliderKey;
            cap.classList.add("grabbing");
            drag = { pointerId: ev.pointerId, startY: ev.clientY, startVal: currentVal, hasMoved: false };
          });
          cap.addEventListener("pointermove", (ev) => {
            if (!drag || drag.pointerId !== ev.pointerId) return;
            const dy = drag.startY - ev.clientY;
            if (!drag.hasMoved) {
              if (Math.abs(dy) < 4) return;
              drag.hasMoved = true;
            }
            const rect = well.getBoundingClientRect();
            const capH = 22;
            const travel = Math.max(10, rect.height - capH);
            const raw = drag.startVal + (dy / travel);
            const v = Math.max(0, Math.min(1, Math.round(raw * 200) / 200));
            setValue(v);
            throttledSlider(opts.sliderKey, () => opts.onInput(v));
          });
          cap.addEventListener("pointerup", (ev) => {
            if (!drag || drag.pointerId !== ev.pointerId) return;
            const moved = drag.hasMoved;
            drag = null;
            cap.classList.remove("grabbing");
            activeSlider = null;
            if (!moved) {
              const prevTap = (tapState[opts.sliderKey] && tapState[opts.sliderKey].lastTap) || 0;
              const now = Date.now();
              if (now - prevTap < 340) {
                tapState[opts.sliderKey] = { lastTap: 0 };
                setValue(opts.resetValue);
                opts.onReset();
              } else {
                tapState[opts.sliderKey] = { lastTap: now };
              }
              return;
            }
            opts.onCommit(currentVal);
          });
          cap.addEventListener("pointercancel", () => {
            const moved = drag && drag.hasMoved;
            drag = null;
            cap.classList.remove("grabbing");
            activeSlider = null;
            if (moved && opts.onCancel) opts.onCancel();
          });

          return { well, cap, vuMaskL, vuMaskR, setValue };
        }

        function resetMasterFader() {
          if (masterHFader) masterHFader.setValue(defaultFaderLevel);
          if (consoleMasterEntry) consoleMasterEntry.setValue(defaultFaderLevel);
          sendCmd({ type: "setMasterVolume", volume: defaultFaderLevel });
        }
        function resetPadFader() {
          if (padVolHFader) padVolHFader.setValue(defaultFaderLevel);
          sendCmd({ type: "setPadVolume", volume: defaultFaderLevel });
        }
        function resetPadPan() {
          if (padPanHFader) padPanHFader.setValue(0);
          document.getElementById("padPanVal").textContent = "C";
          sendCmd({ type: "setPadPan", pan: 0 });
          sendCmd({ type: "commitPadMix" });
        }
        function resetTrackFader(id, setUiFn) {
          if (setUiFn) setUiFn(defaultFaderLevel);
          sendCmd({ type: "setTrackVolume", trackId: id, volume: defaultFaderLevel });
          sendCmd({ type: "commitTrackMix" });
        }
        function resetTrackPan(id, setUiFn, labelEl) {
          if (setUiFn) setUiFn(0);
          if (labelEl) labelEl.textContent = "C";
          sendCmd({ type: "setTrackPan", trackId: id, pan: 0 });
          sendCmd({ type: "commitTrackMix" });
        }
        function resetBusFader(id, setUiFn) {
          if (setUiFn) setUiFn(0.80);
          sendCmd({ type: "setBusVolume", busId: id, volume: 0.80 });
          sendCmd({ type: "commitBusMix", busId: id });
        }

        function currentDisplayTime() {
          if (!lastState) return 0;
          const dur = Math.max(0, lastState.duration || 0);
          if (!lastState.isPlaying) return Math.min(dur || lastState.currentTime || 0, lastState.currentTime || 0);
          const elapsed = (performance.now() - playheadBasePerf) / 1000;
          const t = playheadBaseTime + Math.max(0, elapsed);
          return dur > 0 ? Math.min(dur, t) : t;
        }

        function hexToRgba(hex, alpha) {
          if (typeof hex !== "string") return "rgba(64,191,239," + alpha + ")";
          const h = hex.replace("#", "").trim();
          if (h.length !== 6) return "rgba(64,191,239," + alpha + ")";
          const r = parseInt(h.slice(0, 2), 16);
          const g = parseInt(h.slice(2, 4), 16);
          const b = parseInt(h.slice(4, 6), 16);
          if (!Number.isFinite(r) || !Number.isFinite(g) || !Number.isFinite(b)) return "rgba(64,191,239," + alpha + ")";
          return "rgba(" + r + "," + g + "," + b + "," + alpha + ")";
        }

        function renderProgressSections(s) {
          const track = document.getElementById("progressBarTrack");
          const ticksEl = document.getElementById("progressTicks");
          if (!track || !ticksEl || !s) return;
          const sections = s.sections || [];
          const dur = Math.max(0.01, s.duration || 0.01);
          const trackW = track.getBoundingClientRect().width || 400;
          const nodes = [];
          for (let i = 0; i < sections.length; i++) {
            const sec = sections[i];
            const start = Math.max(0, Math.min(dur, sec.startTime || 0));
            const end = Math.max(start, Math.min(dur, sec.endTime || dur));
            const leftPct = (start / dur) * 100;
            const widthPct = Math.max(0, ((end - start) / dur) * 100);
            if (widthPct <= 0.05) continue;
            const pxW = (widthPct / 100) * trackW;
            const col = sec.colorHex || "#3aa0ff";
            const seg = document.createElement("div");
            seg.className = "prog-seg" + (sec.isActive ? " active" : "") + (sec.isQueued ? " queued" : "");
            seg.style.left = leftPct.toFixed(3) + "%";
            seg.style.width = widthPct.toFixed(3) + "%";
            seg.style.background = hexToRgba(col, sec.isQueued ? 0.50 : (sec.isActive ? 0.50 : 0.28));
            seg.title = sec.name || "";
            if (pxW >= 64) {
              seg.textContent = sec.name || "";
            } else if (pxW >= 22) {
              seg.textContent = (sec.abbreviation && sec.abbreviation.trim()) ? sec.abbreviation.trim() : (sec.name || "");
            }
            nodes.push(seg);
          }
          ticksEl.replaceChildren(...nodes);
        }

        function updateProgressUI(curTime) {
          const s = lastState;
          if (!s) return;
          const dur = Math.max(0.01, s.duration || 0);
          const pct = Math.max(0, Math.min(100, (curTime / dur) * 100));
          const el = document.getElementById("progElapsed");
          const rem = document.getElementById("progRem");
          const fill = document.getElementById("progressBarFill");
          const needle = document.getElementById("progressNeedle");
          if (el) el.textContent = fmt(curTime);
          if (rem) rem.textContent = "-" + fmt(Math.max(0, (s.duration || 0) - curTime));
          const tlPill = document.getElementById("timelineSummaryPill");
          if (tlPill) tlPill.textContent = "-" + fmt(Math.max(0, (s.duration || 0) - curTime));
          if (fill) fill.style.width = pct.toFixed(2) + "%";
          if (needle) needle.style.left = pct.toFixed(2) + "%";
        }

        function drawWaveform(curTime) {
          const canvas = document.getElementById("waveformCanvas");
          if (!canvas || timelineMode !== "waveform") return;
          const rect = canvas.getBoundingClientRect();
          const w = Math.max(120, Math.floor(rect.width));
          const h = Math.max(40, Math.floor(rect.height));
          const dpr = window.devicePixelRatio || 1;
          if (canvas.width !== Math.floor(w * dpr) || canvas.height !== Math.floor(h * dpr)) {
            canvas.width = Math.floor(w * dpr);
            canvas.height = Math.floor(h * dpr);
          }
          const ctx = canvas.getContext("2d");
          ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
          ctx.clearRect(0, 0, w, h);

          const s = lastState;
          if (!s) return;
          const dur = Math.max(0.01, s.duration || (lastWaveform && lastWaveform.duration) || 0.01);
          const sections = s.sections || [];

          for (let i = 0; i < sections.length; i++) {
            const sec = sections[i];
            const x1 = Math.max(0, Math.min(w, (sec.startTime / dur) * w));
            const x2 = Math.max(x1, Math.min(w, (sec.endTime / dur) * w));
            const col = sec.colorHex || "#3aa0ff";
            ctx.save();
            ctx.globalAlpha = sec.isActive ? 0.24 : (sec.isQueued ? 0.22 : 0.14);
            ctx.fillStyle = col;
            ctx.fillRect(x1, 0, Math.max(1, x2 - x1), h);
            ctx.restore();

            ctx.strokeStyle = "rgba(255,255,255,0.16)";
            ctx.lineWidth = 1;
            ctx.beginPath();
            ctx.moveTo(x1, 0);
            ctx.lineTo(x1, h);
            ctx.stroke();

            const secW = x2 - x1;
            if (secW >= 20) {
              ctx.save();
              ctx.beginPath();
              ctx.rect(x1 + 3, 0, Math.max(0, secW - 6), 16);
              ctx.clip();
              ctx.fillStyle = sec.isActive ? "#f3f5f8" : "rgba(243,245,248,0.75)";
              ctx.font = "700 10px -apple-system, BlinkMacSystemFont, sans-serif";
              const fullName = sec.name || "";
              const label = ctx.measureText(fullName).width <= secW - 8
                ? fullName
                : ((sec.abbreviation && sec.abbreviation.trim()) || fullName);
              ctx.fillText(label, x1 + 4, 12);
              ctx.restore();
            }
          }

          const playX = Math.max(0, Math.min(w, (curTime / dur) * w));
          const peaks = (lastWaveform && lastWaveform.peaks) || [];
          const midY = h * 0.62;
          const ampScale = h * 0.32;

          if (peaks.length > 0) {
            const step = w / peaks.length;
            const barW = Math.max(1, step - 0.8);
            for (let i = 0; i < peaks.length; i++) {
              const x = i * step;
              const v = Math.max(0, Math.min(100, peaks[i])) / 100;
              const bh = Math.max(1.2, v * ampScale);
              ctx.fillStyle = x <= playX ? "#3aa0ff" : "rgba(139,147,166,0.52)";
              ctx.fillRect(x, midY - bh, barW, bh * 2);
            }
          }

          ctx.strokeStyle = "#f3f5f8";
          ctx.lineWidth = 1.8;
          ctx.beginPath();
          ctx.moveTo(playX, 0);
          ctx.lineTo(playX, h);
          ctx.stroke();

          const remEl = document.getElementById("waveRemTime");
          const remText = "-" + fmt(Math.max(0, (s.duration || 0) - curTime));
          if (remEl) remEl.textContent = remText;
          const tlPill = document.getElementById("timelineSummaryPill");
          if (tlPill) tlPill.textContent = remText;
        }

        function handleTimelineTap(ratio) {
          if (!lastState) return;
          const dur = Math.max(0, lastState.duration || 0);
          if (dur <= 0) return;
          const targetSec = Math.max(0, Math.min(dur, ratio * dur));
          if (lastState.isPlaying) {
            const sections = lastState.sections || [];
            const idx = sections.findIndex(sec => targetSec >= sec.startTime && targetSec < sec.endTime);
            if (idx >= 0) sendCmd({ type: "jumpSection", sectionIndex: idx });
          } else {
            sendCmd({ type: "seek", time: targetSec });
          }
        }

        function stopPlayheadLoop() {
          if (rafId !== null) {
            cancelAnimationFrame(rafId);
            rafId = null;
          }
        }
        function startPlayheadLoop() {
          if (rafId !== null) return;
          function step() {
            if (!lastState || !lastState.isPlaying || timelineMode === "none") {
              rafId = null;
              return;
            }
            const t = currentDisplayTime();
            const metaEl = document.getElementById("songMeta");
            if (metaEl) {
              metaEl.textContent = `${fmtBpm(lastState.bpm)} BPM • Key ${lastState.musicalKey} • ${fmt(t)} / ${fmt(lastState.duration)}`;
            }
            const tlPill = document.getElementById("timelineSummaryPill");
            if (tlPill) tlPill.textContent = "-" + fmt(Math.max(0, (lastState.duration || 0) - t));
            if (!collapsed.timeline) {
              if (timelineMode === "waveform") {
                drawWaveform(t);
              } else if (timelineMode === "progress") {
                updateProgressUI(t);
              }
            }
            rafId = requestAnimationFrame(step);
          }
          rafId = requestAnimationFrame(step);
        }

        function bindSplitter(id, axis, cssVar, lsKey, defaultVal, minVal, maxFn, onCommitExtra, onDoubleReset) {
          const el = document.getElementById(id);
          if (!el) return;
          let state = null;
          el.addEventListener("pointerdown", (ev) => {
            ev.preventDefault();
            try { el.setPointerCapture(ev.pointerId); } catch (_) {}
            el.classList.add("dragging");
            document.body.style.userSelect = "none";
            let cur = parseFloat(getComputedStyle(document.documentElement).getPropertyValue(cssVar)) || defaultVal;
            if (id === "splitterBottom" && !document.getElementById("mainUI").classList.contains("custom-dock-h")) {
              const colMixer = document.getElementById("colMixer");
              cur = (colMixer && colMixer.offsetHeight) ? colMixer.offsetHeight : defaultVal;
              document.documentElement.style.setProperty(cssVar, cur + "px");
              document.getElementById("mainUI").classList.add("custom-dock-h");
            }
            state = { pointerId: ev.pointerId, startPos: axis === "x" ? ev.clientX : ev.clientY, startSize: cur };
          });
          el.addEventListener("pointermove", (ev) => {
            if (!state || state.pointerId !== ev.pointerId) return;
            const delta = (axis === "x" ? ev.clientX : ev.clientY) - state.startPos;
            const signedDelta = (id === "splitterLeft") ? delta : -delta;
            const maxVal = maxFn();
            const next = Math.round(Math.max(minVal, Math.min(maxVal, state.startSize + signedDelta)));
            document.documentElement.style.setProperty(cssVar, next + "px");
            state.current = next;
          });
          function finish(ev) {
            if (!state || state.pointerId !== ev.pointerId) return;
            el.classList.remove("dragging");
            document.body.style.userSelect = "";
            if (typeof state.current === "number") {
              savePref(lsKey, state.current);
              if (onCommitExtra) onCommitExtra();
            }
            state = null;
          }
          el.addEventListener("pointerup", finish);
          el.addEventListener("pointercancel", finish);
          el.addEventListener("dblclick", () => {
            document.documentElement.style.setProperty(cssVar, defaultVal + "px");
            removePref(lsKey);
            if (onDoubleReset) onDoubleReset();
          });
        }

        function bindStaticControls() {
          applyLayoutPrefs();
          syncMixerChrome();
          syncTimelineChrome();
          syncCollapseChrome();

          masterHFader = createHorizontalFader({
            id: "masterVol",
            sliderKey: "__master__",
            min: 0, max: 1,
            initialValue: 0.80,
            resetValue: defaultFaderLevel,
            extraClass: "master-fader",
            onInput: (v) => sendCmd({ type: "setMasterVolume", volume: v }),
            onCommit: (v) => sendCmd({ type: "setMasterVolume", volume: v }),
            onReset: () => sendCmd({ type: "setMasterVolume", volume: defaultFaderLevel })
          });
          document.getElementById("masterVolSlot").replaceChildren(masterHFader.well);

          padVolHFader = createHorizontalFader({
            id: "padVol",
            sliderKey: "__pad__",
            min: 0, max: 1,
            initialValue: 0.80,
            resetValue: defaultFaderLevel,
            onInput: (v) => sendCmd({ type: "setPadVolume", volume: v }),
            onCommit: (v) => sendCmd({ type: "setPadVolume", volume: v }),
            onReset: () => sendCmd({ type: "setPadVolume", volume: defaultFaderLevel })
          });
          document.getElementById("padVolSlot").replaceChildren(padVolHFader.well);

          padPanHFader = createHorizontalFader({
            id: "padPan",
            sliderKey: "__padPan__",
            min: -1, max: 1,
            bipolar: true,
            initialValue: 0,
            resetValue: 0,
            extraClass: "pan-fader",
            onUiUpdate: (p) => { document.getElementById("padPanVal").textContent = fmtPan(p); },
            onInput: (p) => sendCmd({ type: "setPadPan", pan: p }),
            onCommit: (p) => {
              sendCmd({ type: "setPadPan", pan: p });
              sendCmd({ type: "commitPadMix" });
            },
            onReset: () => {
              sendCmd({ type: "setPadPan", pan: 0 });
              sendCmd({ type: "commitPadMix" });
            },
            onCancel: () => sendCmd({ type: "commitPadMix" })
          });
          document.getElementById("padPanSlot").replaceChildren(padPanHFader.well);

          const pwInput = document.getElementById("pwInput");
          pwInput.addEventListener("keydown", (event) => {
            if (event.key === "Enter") submitAuth();
          });
          document.getElementById("unlockBtn").addEventListener("click", submitAuth);

          document.getElementById("timelineModeSelect").addEventListener("change", (ev) => {
            timelineMode = ev.target.value;
            savePref("pb_remote_timeline_mode", timelineMode);
            syncTimelineChrome();
            if (lastState && lastState.isPlaying && timelineMode !== "none") startPlayheadLoop();
            else stopPlayheadLoop();
          });

          document.getElementById("waveformCanvas").addEventListener("click", (ev) => {
            const rect = ev.currentTarget.getBoundingClientRect();
            if (rect.width <= 0) return;
            handleTimelineTap((ev.clientX - rect.left) / rect.width);
          });
          document.getElementById("progressBarTrack").addEventListener("click", (ev) => {
            const rect = ev.currentTarget.getBoundingClientRect();
            if (rect.width <= 0) return;
            handleTimelineTap((ev.clientX - rect.left) / rect.width);
          });

          document.getElementById("playBtn").addEventListener("click", () => sendCmd({ type: "playPause" }));
          document.getElementById("rtzBtn").addEventListener("click", () => sendCmd({ type: "rtz" }));
          document.getElementById("fadeBtn").addEventListener("click", () => sendCmd({ type: "fade" }));
          document.getElementById("prevSongBtn").addEventListener("click", () => sendCmd({ type: "prevSong" }));
          document.getElementById("nextSongBtn").addEventListener("click", () => sendCmd({ type: "nextSong" }));
          document.getElementById("loop1xBtn").addEventListener("click", () => sendCmd({ type: "toggleSingleLoop" }));
          document.getElementById("loopInfBtn").addEventListener("click", () => sendCmd({ type: "toggleInfiniteLoop" }));

          document.getElementById("padLinkBtn").addEventListener("click", () => sendCmd({ type: "togglePadLink" }));
          document.getElementById("padFireBtn").addEventListener("click", () => sendCmd({ type: "togglePad" }));
          document.getElementById("padPackSelect").addEventListener("change", (ev) => {
            sendCmd({ type: "setPadPack", padPackId: ev.target.value });
          });
          document.getElementById("padMuteBtn").addEventListener("click", () => sendCmd({ type: "togglePadMute" }));
          document.getElementById("padSoloBtn").addEventListener("click", () => sendCmd({ type: "togglePadSolo" }));

          document.getElementById("mixerTabTracks").addEventListener("click", () => {
            if (mixerTab === "tracks") return;
            mixerTab = "tracks";
            savePref("pb_remote_mixer_tab", mixerTab);
            syncMixerChrome();
            if (lastState) renderMixer(lastState);
          });
          document.getElementById("mixerTabBuses").addEventListener("click", () => {
            if (mixerTab === "buses") return;
            mixerTab = "buses";
            savePref("pb_remote_mixer_tab", mixerTab);
            syncMixerChrome();
            if (lastState) renderMixer(lastState);
          });
          document.getElementById("mixerLayoutBtn").addEventListener("click", () => {
            mixerLayout = (mixerLayout === "horizontal") ? "side" : "horizontal";
            savePref("pb_remote_mixer_layout", mixerLayout);
            syncMixerChrome();
            syncCollapseChrome();
            if (lastState) renderMixer(lastState);
          });

          document.getElementById("setlistCollapseBtn").addEventListener("click", () => toggleCollapsed("setlist"));
          document.getElementById("setlistCollapsedRail").addEventListener("click", () => toggleCollapsed("setlist"));
          document.getElementById("timelineCollapseBtn").addEventListener("click", () => toggleCollapsed("timeline"));
          document.getElementById("sectionsCollapseBtn").addEventListener("click", () => toggleCollapsed("sections"));
          document.getElementById("padCollapseBtn").addEventListener("click", () => toggleCollapsed("pad"));
          document.getElementById("mixerCollapseBtn").addEventListener("click", () => toggleCollapsed("mixer"));
          document.getElementById("mixerCollapsedRail").addEventListener("click", () => toggleCollapsed("mixer"));

          bindSplitter(
            "splitterLeft", "x", "--setlist-w", "pb_remote_setlist_w", DEFAULT_SETLIST_W, 180,
            () => {
              const total = document.getElementById("mainUI").clientWidth || window.innerWidth;
              const other = (mixerLayout === "side")
                ? (parseFloat(getComputedStyle(document.documentElement).getPropertyValue("--mixer-w")) || DEFAULT_MIXER_W)
                : 0;
              return Math.max(180, Math.min(540, total - other - 300));
            }
          );
          bindSplitter(
            "splitterRight", "x", "--mixer-w", "pb_remote_mixer_w", DEFAULT_MIXER_W, 260,
            () => {
              const total = document.getElementById("mainUI").clientWidth || window.innerWidth;
              const other = parseFloat(getComputedStyle(document.documentElement).getPropertyValue("--setlist-w")) || DEFAULT_SETLIST_W;
              return Math.max(260, Math.min(680, total - other - 300));
            }
          );
          bindSplitter(
            "splitterBottom", "y", "--dock-h", "pb_remote_dock_h", DEFAULT_DOCK_H, 200,
            () => {
              const totalH = document.getElementById("mainUI").clientHeight || window.innerHeight;
              return Math.max(200, Math.min(560, totalH - 190));
            },
            null,
            () => { document.getElementById("mainUI").classList.remove("custom-dock-h"); }
          );

          window.addEventListener("resize", () => {
            syncCollapseChrome();
            if (!collapsed.timeline) {
              if (timelineMode === "waveform") drawWaveform(currentDisplayTime());
              else if (timelineMode === "progress" && lastState) renderProgressSections(lastState);
            }
          });
        }

        function connect() {
          if (retryTimer) { clearTimeout(retryTimer); retryTimer = null; }
          const proto = location.protocol === "https:" ? "wss://" : "ws://";
          const sock = new WebSocket(proto + location.host + "/ws");
          ws = sock;
          sock.onopen = () => {
            if (sock !== ws) return;
            if (offlineShowTimer) { clearTimeout(offlineShowTimer); offlineShowTimer = null; }
            if (retryTimer) { clearTimeout(retryTimer); retryTimer = null; }
            if (offlineOverlayEl) offlineOverlayEl.classList.remove("visible");
            if (offlineStatusTextEl) offlineStatusTextEl.textContent = "Attempting to reconnect...";
            const el = document.getElementById("conn");
            el.textContent = "Connected";
            el.className = "badge ok";
          };
          sock.onclose = () => {
            if (sock !== ws || isIntentionalUnload) return;
            const el = document.getElementById("conn");
            el.textContent = "Offline";
            el.className = "badge";
            stopPlayheadLoop();
            if (offlineStatusTextEl) offlineStatusTextEl.textContent = "Attempting to reconnect...";
            if (offlineOverlayEl && !offlineOverlayEl.classList.contains("visible") && !offlineShowTimer) {
              offlineShowTimer = setTimeout(() => {
                offlineShowTimer = null;
                if (!isIntentionalUnload) offlineOverlayEl.classList.add("visible");
              }, 350);
            }
            if (retryTimer) clearTimeout(retryTimer);
            retryTimer = setTimeout(connect, 1500);
          };
          sock.onmessage = (ev) => {
            if (sock !== ws) return;
            const msg = JSON.parse(ev.data);
            if (msg.type === "authRequired") {
              document.getElementById("authCard").style.display = "block";
              document.getElementById("mainUI").style.display = "none";
              document.getElementById("authErr").textContent = "";
              return;
            }
            if (msg.type === "authFailed") {
              document.getElementById("authCard").style.display = "block";
              document.getElementById("mainUI").style.display = "none";
              document.getElementById("authErr").textContent = msg.locked
                ? "Too many attempts. Try again in 30s."
                : "Incorrect password.";
              return;
            }
            if (msg.type === "meters") {
              lastMeters = msg;
              applyMeters(msg);
              return;
            }
            if (msg.type === "waveform") {
              lastWaveform = msg;
              if (timelineMode === "waveform") drawWaveform(currentDisplayTime());
              return;
            }
            if (msg.type !== "state") {
              return;
            }
            document.getElementById("authCard").style.display = "none";
            document.getElementById("mainUI").style.display = "";
            lastState = msg;
            playheadBaseTime = msg.currentTime || 0;
            playheadBasePerf = performance.now();
            render(msg);
          };
        }

        function applyMeters(m) {
          if (!m) return;
          const isHoriz = (mixerLayout === "horizontal");
          const mst = m.master || [0, 0];
          setHMask(document.getElementById("masterMeterL"), mst[0]);
          setHMask(document.getElementById("masterMeterR"), mst[1]);
          if (consoleMasterEntry) {
            setVMask(consoleMasterEntry.vuMaskL, mst[0]);
            setVMask(consoleMasterEntry.vuMaskR, mst[1]);
          }

          const pad = m.pad || [0, 0];
          setHMask(document.getElementById("padMeterL"), pad[0]);
          setHMask(document.getElementById("padMeterR"), pad[1]);

          const tMap = m.tracks || {};
          for (const [id, entry] of trackDomById.entries()) {
            const pair = tMap[id] || [0, 0];
            if (isHoriz) {
              setVMask(entry.vuMaskL, pair[0]);
              setVMask(entry.vuMaskR, pair[1]);
            } else {
              setHMask(entry.vuMaskL, pair[0]);
              setHMask(entry.vuMaskR, pair[1]);
            }
          }

          const bMap = m.buses || {};
          for (const [id, entry] of busDomById.entries()) {
            const pair = bMap[id] || [0, 0];
            if (isHoriz) {
              setVMask(entry.vuMaskL, pair[0]);
              setVMask(entry.vuMaskR, pair[1]);
            } else {
              setHMask(entry.vuMaskL, pair[0]);
              setHMask(entry.vuMaskR, pair[1]);
            }
          }
        }

        function stripCapClassForTrack(t) {
          const role = (t.role || "").toLowerCase();
          if (role === "click") return "click";
          if (role === "guide") return "guide";
          if (role === "pad") return "pad";
          return "";
        }
        function stripCapClassForBus(b) {
          const n = (b.name || "").toLowerCase();
          if (n === "click") return "click";
          if (n === "guide") return "guide";
          if (n === "pad") return "pad";
          return "";
        }

        function buildSideTrackRow(t) {
          const item = document.createElement("div");
          item.className = "track-item";
          const row = document.createElement("div");
          row.className = "track-row";

          const nameWrap = document.createElement("div");
          nameWrap.className = "track-name-wrap";
          const nameEl = document.createElement("div");
          nameEl.className = "track-name";
          nameEl.textContent = t.shortName || t.name || "";
          nameEl.title = t.name || "";
          nameWrap.appendChild(nameEl);

          const fmCol = document.createElement("div");
          fmCol.className = "fader-meter-col";
          const volKey = "trkVol:" + t.id;
          const volFader = createHorizontalFader({
            sliderKey: volKey,
            min: 0, max: 1,
            initialValue: t.volume,
            resetValue: defaultFaderLevel,
            onInput: (v) => sendCmd({ type: "setTrackVolume", trackId: t.id, volume: v }),
            onCommit: (v) => {
              sendCmd({ type: "setTrackVolume", trackId: t.id, volume: v });
              sendCmd({ type: "commitTrackMix" });
            },
            onReset: () => resetTrackFader(t.id, null),
            onCancel: () => sendCmd({ type: "commitTrackMix" })
          });

          const vu = makeHVuPair();
          fmCol.appendChild(volFader.well);
          fmCol.appendChild(vu.wrap);

          const muteBtn = document.createElement("button");
          muteBtn.className = "mini-btn" + (t.isMuted ? " muted" : "");
          muteBtn.textContent = "M";
          muteBtn.addEventListener("click", () => sendCmd({ type: "toggleMute", trackId: t.id }));

          const soloBtn = document.createElement("button");
          soloBtn.className = "mini-btn" + (t.isSoloed ? " soloed" : "");
          soloBtn.textContent = "S";
          soloBtn.addEventListener("click", () => sendCmd({ type: "toggleSolo", trackId: t.id }));

          row.appendChild(nameWrap);
          row.appendChild(fmCol);
          row.appendChild(muteBtn);
          row.appendChild(soloBtn);

          const panRow = document.createElement("div");
          panRow.className = "pan-subrow";
          const panLabel = document.createElement("div");
          panLabel.className = "pan-label";
          panLabel.textContent = "PAN";
          const panVal = document.createElement("div");
          panVal.className = "pan-val";
          panVal.textContent = fmtPan(t.pan);
          const panKey = "trkPan:" + t.id;
          const panFader = createHorizontalFader({
            sliderKey: panKey,
            min: -1, max: 1,
            bipolar: true,
            initialValue: typeof t.pan === "number" ? t.pan : 0,
            resetValue: 0,
            extraClass: "pan-fader",
            onUiUpdate: (p) => { panVal.textContent = fmtPan(p); },
            onInput: (p) => sendCmd({ type: "setTrackPan", trackId: t.id, pan: p }),
            onCommit: (p) => {
              sendCmd({ type: "setTrackPan", trackId: t.id, pan: p });
              sendCmd({ type: "commitTrackMix" });
            },
            onReset: () => resetTrackPan(t.id, null, panVal),
            onCancel: () => sendCmd({ type: "commitTrackMix" })
          });
          panRow.appendChild(panLabel);
          panRow.appendChild(panFader.well);
          panRow.appendChild(panVal);

          item.appendChild(row);
          item.appendChild(panRow);

          trackDomById.set(t.id, {
            nameEl, panVal, muteBtn, soloBtn,
            vuMaskL: vu.maskL, vuMaskR: vu.maskR,
            setVolume: volFader.setValue,
            setPan: panFader.setValue
          });
          return item;
        }

        function buildSideBusRow(b) {
          const item = document.createElement("div");
          item.className = "track-item";
          const row = document.createElement("div");
          row.className = "track-row";

          const nameWrap = document.createElement("div");
          nameWrap.className = "track-name-wrap";
          const nameEl = document.createElement("div");
          nameEl.className = "track-name";
          nameEl.textContent = b.shortName || b.name || "";
          nameEl.title = b.name || "";
          const outEl = document.createElement("div");
          outEl.className = "bus-out";
          outEl.textContent = b.physicalOutputChannel || "";
          nameWrap.appendChild(nameEl);
          nameWrap.appendChild(outEl);

          const fmCol = document.createElement("div");
          fmCol.className = "fader-meter-col";
          const busKey = "busVol:" + b.id;
          const volFader = createHorizontalFader({
            sliderKey: busKey,
            min: 0, max: 1,
            initialValue: b.volume,
            resetValue: 0.80,
            onInput: (v) => sendCmd({ type: "setBusVolume", busId: b.id, volume: v }),
            onCommit: (v) => {
              sendCmd({ type: "setBusVolume", busId: b.id, volume: v });
              sendCmd({ type: "commitBusMix", busId: b.id });
            },
            onReset: () => resetBusFader(b.id, null),
            onCancel: () => sendCmd({ type: "commitBusMix", busId: b.id })
          });

          const vu = makeHVuPair();
          fmCol.appendChild(volFader.well);
          fmCol.appendChild(vu.wrap);

          const muteBtn = document.createElement("button");
          muteBtn.className = "mini-btn" + (b.isMuted ? " muted" : "");
          muteBtn.textContent = "M";
          muteBtn.addEventListener("click", () => sendCmd({ type: "toggleBusMute", busId: b.id }));

          const soloBtn = document.createElement("button");
          soloBtn.className = "mini-btn" + (b.isSoloed ? " soloed" : (b.isSoloSafe ? " solo-safe" : ""));
          soloBtn.textContent = "S";
          soloBtn.addEventListener("click", () => sendCmd({ type: "toggleBusSolo", busId: b.id }));

          row.appendChild(nameWrap);
          row.appendChild(fmCol);
          row.appendChild(muteBtn);
          row.appendChild(soloBtn);
          item.appendChild(row);

          busDomById.set(b.id, {
            nameEl, outEl, muteBtn, soloBtn,
            vuMaskL: vu.maskL, vuMaskR: vu.maskR,
            setVolume: volFader.setValue
          });
          return item;
        }

        function buildConsoleMasterStrip(s) {
          const strip = document.createElement("div");
          strip.className = "console-strip master-strip";

          const badge = document.createElement("div");
          badge.className = "strip-badge";
          badge.textContent = "MASTER";

          const levelEl = document.createElement("div");
          levelEl.className = "strip-submeta";
          levelEl.textContent = fmtLevelPct(s.masterVolume);

          const fader = createVerticalFaderWell({
            sliderKey: "__master__",
            initialValue: s.masterVolume,
            resetValue: defaultFaderLevel,
            capClass: "master",
            onUiUpdate: (v) => { levelEl.textContent = fmtLevelPct(v); },
            onInput: (v) => sendCmd({ type: "setMasterVolume", volume: v }),
            onCommit: (v) => sendCmd({ type: "setMasterVolume", volume: v }),
            onReset: () => sendCmd({ type: "setMasterVolume", volume: defaultFaderLevel }),
            onCancel: () => {}
          });

          const nameEl = document.createElement("div");
          nameEl.className = "strip-name";
          nameEl.textContent = "MASTER";

          strip.appendChild(badge);
          strip.appendChild(levelEl);
          strip.appendChild(fader.well);
          strip.appendChild(nameEl);

          consoleMasterEntry = {
            levelEl,
            vuMaskL: fader.vuMaskL,
            vuMaskR: fader.vuMaskR,
            setValue: fader.setValue
          };
          return strip;
        }

        function buildConsoleTrackStrip(t) {
          const strip = document.createElement("div");
          strip.className = "console-strip";

          const btns = document.createElement("div");
          btns.className = "strip-btns";
          const muteBtn = document.createElement("button");
          muteBtn.className = "mini-btn" + (t.isMuted ? " muted" : "");
          muteBtn.textContent = "M";
          muteBtn.addEventListener("click", () => sendCmd({ type: "toggleMute", trackId: t.id }));
          const soloBtn = document.createElement("button");
          soloBtn.className = "mini-btn" + (t.isSoloed ? " soloed" : "");
          soloBtn.textContent = "S";
          soloBtn.addEventListener("click", () => sendCmd({ type: "toggleSolo", trackId: t.id }));
          btns.appendChild(muteBtn);
          btns.appendChild(soloBtn);

          const panWrap = document.createElement("div");
          panWrap.className = "strip-pan-wrap";
          const panVal = document.createElement("div");
          panVal.className = "strip-submeta";
          panVal.textContent = fmtPan(t.pan);
          const panKey = "trkPan:" + t.id;
          const panFader = createHorizontalFader({
            sliderKey: panKey,
            min: -1, max: 1,
            bipolar: true,
            compactPan: true,
            initialValue: typeof t.pan === "number" ? t.pan : 0,
            resetValue: 0,
            extraClass: "pan-fader pan-compact",
            onUiUpdate: (p) => { panVal.textContent = fmtPan(p); },
            onInput: (p) => sendCmd({ type: "setTrackPan", trackId: t.id, pan: p }),
            onCommit: (p) => {
              sendCmd({ type: "setTrackPan", trackId: t.id, pan: p });
              sendCmd({ type: "commitTrackMix" });
            },
            onReset: () => resetTrackPan(t.id, null, panVal),
            onCancel: () => sendCmd({ type: "commitTrackMix" })
          });
          panWrap.appendChild(panFader.well);
          panWrap.appendChild(panVal);

          const capRole = stripCapClassForTrack(t);
          const volKey = "trkVol:" + t.id;
          const fader = createVerticalFaderWell({
            sliderKey: volKey,
            initialValue: t.volume,
            resetValue: defaultFaderLevel,
            capClass: capRole + (t.isMuted ? " muted" : ""),
            onInput: (v) => sendCmd({ type: "setTrackVolume", trackId: t.id, volume: v }),
            onCommit: (v) => {
              sendCmd({ type: "setTrackVolume", trackId: t.id, volume: v });
              sendCmd({ type: "commitTrackMix" });
            },
            onReset: () => resetTrackFader(t.id, null),
            onCancel: () => sendCmd({ type: "commitTrackMix" })
          });

          const nameEl = document.createElement("div");
          nameEl.className = "strip-name";
          nameEl.textContent = t.shortName || t.name || "";
          nameEl.title = t.name || "";

          strip.appendChild(btns);
          strip.appendChild(panWrap);
          strip.appendChild(fader.well);
          strip.appendChild(nameEl);

          trackDomById.set(t.id, {
            nameEl, panVal, muteBtn, soloBtn,
            capEl: fader.cap, capRole,
            vuMaskL: fader.vuMaskL, vuMaskR: fader.vuMaskR,
            setVolume: fader.setValue,
            setPan: panFader.setValue
          });
          return strip;
        }

        function buildConsoleBusStrip(b) {
          const strip = document.createElement("div");
          strip.className = "console-strip";

          const btns = document.createElement("div");
          btns.className = "strip-btns";
          const muteBtn = document.createElement("button");
          muteBtn.className = "mini-btn" + (b.isMuted ? " muted" : "");
          muteBtn.textContent = "M";
          muteBtn.addEventListener("click", () => sendCmd({ type: "toggleBusMute", busId: b.id }));
          const soloBtn = document.createElement("button");
          soloBtn.className = "mini-btn" + (b.isSoloed ? " soloed" : (b.isSoloSafe ? " solo-safe" : ""));
          soloBtn.textContent = "S";
          soloBtn.addEventListener("click", () => sendCmd({ type: "toggleBusSolo", busId: b.id }));
          btns.appendChild(muteBtn);
          btns.appendChild(soloBtn);

          const outEl = document.createElement("div");
          outEl.className = "strip-bus-pill";
          outEl.textContent = b.physicalOutputChannel || "";

          const capRole = stripCapClassForBus(b);
          const busKey = "busVol:" + b.id;
          const fader = createVerticalFaderWell({
            sliderKey: busKey,
            initialValue: b.volume,
            resetValue: 0.80,
            capClass: capRole + (b.isMuted ? " muted" : ""),
            onInput: (v) => sendCmd({ type: "setBusVolume", busId: b.id, volume: v }),
            onCommit: (v) => {
              sendCmd({ type: "setBusVolume", busId: b.id, volume: v });
              sendCmd({ type: "commitBusMix", busId: b.id });
            },
            onReset: () => resetBusFader(b.id, null),
            onCancel: () => sendCmd({ type: "commitBusMix", busId: b.id })
          });

          const nameEl = document.createElement("div");
          nameEl.className = "strip-name";
          nameEl.textContent = b.shortName || b.name || "";
          nameEl.title = b.name || "";

          strip.appendChild(btns);
          strip.appendChild(outEl);
          strip.appendChild(fader.well);
          strip.appendChild(nameEl);

          busDomById.set(b.id, {
            nameEl, outEl, muteBtn, soloBtn,
            capEl: fader.cap, capRole,
            vuMaskL: fader.vuMaskL, vuMaskR: fader.vuMaskR,
            setVolume: fader.setValue
          });
          return strip;
        }

        function renderMixer(s) {
          const tracks = s.tracks || [];
          const buses = s.buses || [];
          const isHoriz = (mixerLayout === "horizontal");
          const isBuses = (mixerTab === "buses");
          const items = isBuses ? buses : tracks;
          const idsKey = items.map(x => x.id).join("|");
          const mixerKey = mixerLayout + "|" + mixerTab + "|" + idsKey;
          const bodyEl = document.getElementById("mixerBody");

          if (mixerKey !== renderedMixerKey) {
            renderedMixerKey = mixerKey;
            trackDomById.clear();
            busDomById.clear();
            consoleMasterEntry = null;

            if (isHoriz) {
              const rack = document.createElement("div");
              rack.className = "console-rack";
              const masterStrip = buildConsoleMasterStrip(s);
              const divider = document.createElement("div");
              divider.className = "console-divider";
              const scroll = document.createElement("div");
              scroll.className = "console-scroll";
              const strips = isBuses
                ? buses.map(b => buildConsoleBusStrip(b))
                : tracks.map(t => buildConsoleTrackStrip(t));
              scroll.replaceChildren(...strips);
              rack.appendChild(masterStrip);
              rack.appendChild(divider);
              rack.appendChild(scroll);
              bodyEl.replaceChildren(rack);
            } else {
              const list = document.createElement("div");
              list.id = "tracks";
              const rows = isBuses
                ? buses.map(b => buildSideBusRow(b))
                : tracks.map(t => buildSideTrackRow(t));
              list.replaceChildren(...rows);
              bodyEl.replaceChildren(list);
            }
            if (lastMeters) applyMeters(lastMeters);
            return;
          }

          if (consoleMasterEntry && activeSlider !== "__master__") {
            consoleMasterEntry.setValue(s.masterVolume);
          }

          if (isBuses) {
            for (const b of buses) {
              const entry = busDomById.get(b.id);
              if (!entry) continue;
              entry.nameEl.textContent = b.shortName || b.name || "";
              entry.nameEl.title = b.name || "";
              entry.outEl.textContent = b.physicalOutputChannel || "";
              if (activeSlider !== ("busVol:" + b.id)) entry.setVolume(b.volume);
              entry.muteBtn.className = "mini-btn" + (b.isMuted ? " muted" : "");
              entry.soloBtn.className = "mini-btn" + (b.isSoloed ? " soloed" : (b.isSoloSafe ? " solo-safe" : ""));
              if (entry.capEl) {
                entry.capEl.className = "vfader-cap" + (entry.capRole ? " " + entry.capRole : "") + (b.isMuted ? " muted" : "");
              }
            }
          } else {
            for (const t of tracks) {
              const entry = trackDomById.get(t.id);
              if (!entry) continue;
              entry.nameEl.textContent = t.shortName || t.name || "";
              entry.nameEl.title = t.name || "";
              if (activeSlider !== ("trkVol:" + t.id)) entry.setVolume(t.volume);
              if (activeSlider !== ("trkPan:" + t.id) && entry.setPan) {
                entry.setPan(typeof t.pan === "number" ? t.pan : 0);
              }
              entry.muteBtn.className = "mini-btn" + (t.isMuted ? " muted" : "");
              entry.soloBtn.className = "mini-btn" + (t.isSoloed ? " soloed" : "");
              if (entry.capEl) {
                entry.capEl.className = "vfader-cap" + (entry.capRole ? " " + entry.capRole : "") + (t.isMuted ? " muted" : "");
              }
            }
          }
        }

        function render(s) {
          if (typeof s.defaultFaderLevel === "number") defaultFaderLevel = s.defaultFaderLevel;
          document.getElementById("songTitle").textContent = s.songTitle || "Untitled";
          document.getElementById("songArtist").textContent = s.artist || "";
          document.getElementById("songMeta").textContent =
            `${fmtBpm(s.bpm)} BPM • Key ${s.musicalKey} • ${fmt(s.currentTime)} / ${fmt(s.duration)}`;
          const playBtn = document.getElementById("playBtn");
          playBtn.textContent = s.isPlaying ? "PAUSE" : "PLAY";
          playBtn.className = s.isPlaying ? "play playing" : "play";
          const rtzBtn = document.getElementById("rtzBtn");
          if (s.isPostSongClickActive && !s.isPlaying) {
            rtzBtn.textContent = "STOP";
            rtzBtn.className = "stop-click";
          } else {
            rtzBtn.textContent = "RTZ";
            rtzBtn.className = "";
          }
          const loop1xBtn = document.getElementById("loop1xBtn");
          loop1xBtn.className = "span2" + (s.isLoopActive && s.loopMode === "single" ? " loop-active" : "");
          const loopInfBtn = document.getElementById("loopInfBtn");
          loopInfBtn.className = "span2" + (s.isLoopActive && s.loopMode === "infinite" ? " loop-active" : "");
          const tlPill = document.getElementById("timelineSummaryPill");
          if (tlPill) tlPill.textContent = "-" + fmt(Math.max(0, (s.duration || 0) - (s.currentTime || 0)));
          const mixTracks = s.tracks || [];
          const mixCountEl = document.getElementById("mixerCountPill");
          if (mixCountEl) mixCountEl.textContent = mixTracks.length + (mixTracks.length === 1 ? " Track" : " Tracks");
          const mixRailEl = document.getElementById("mixerRailLabel");
          if (mixRailEl) mixRailEl.textContent = "MIXER • " + mixTracks.length;
          const mixMasterEl = document.getElementById("mixerMasterSummaryPill");
          if (mixMasterEl) mixMasterEl.textContent = "Master " + fmtLevelPct(s.masterVolume);

          if (masterHFader && activeSlider !== "__master__") {
            masterHFader.setValue(s.masterVolume);
          }

          // Timeline ticks, hint, and playhead draw
          const sections = s.sections || [];
          const activeSec = sections.find(sec => sec.isActive);
          document.getElementById("activeSecLabel").textContent = activeSec ? activeSec.name : "";
          document.getElementById("progSecName").textContent = activeSec ? activeSec.name : "";
          document.getElementById("waveHint").textContent = s.isPlaying ? "Tap section to queue" : "Tap to seek";

          renderProgressSections(s);

          if (timelineMode === "waveform") {
            drawWaveform(s.currentTime || 0);
          } else if (timelineMode === "progress") {
            updateProgressUI(s.currentTime || 0);
          }
          if (s.isPlaying && timelineMode !== "none") {
            startPlayheadLoop();
          } else {
            stopPlayheadLoop();
          }

          const secEl = document.getElementById("sections");
          const activeSecIdx = sections.findIndex(sec => sec.isActive);
          const secButtons = sections.map((sec, idx) => {
            const btn = document.createElement("button");
            btn.className = "sec-btn" + (sec.isActive ? " active" : "") + (sec.isQueued ? " queued" : "");
            if (!sec.isActive && !sec.isQueued && sec.colorHex) {
              btn.style.borderLeftColor = sec.colorHex;
            }
            btn.textContent = sec.name || "";
            btn.addEventListener("click", () => sendCmd({ type: "jumpSection", sectionIndex: idx }));
            return btn;
          });
          secEl.replaceChildren(...secButtons);
          const activeKeyNow = (s.currentSongIndex || 0) + ":" + activeSecIdx;
          if (activeSecIdx >= 0 && activeKeyNow !== lastActiveSectionKey) {
            lastActiveSectionKey = activeKeyNow;
            if (!collapsed.sections && mixerLayout === "horizontal" && secButtons[activeSecIdx]) {
              secButtons[activeSecIdx].scrollIntoView({ behavior: "smooth", inline: "center", block: "nearest" });
            }
          }

          if (s.pad) {
            const p = s.pad;
            const fireBtn = document.getElementById("padFireBtn");
            fireBtn.className = "pad-fire " + (p.isActive ? "active" : "");
            const linkBtn = document.getElementById("padLinkBtn");
            linkBtn.className = "pad-link " + (p.isLinked ? "linked" : "");

            const packEl = document.getElementById("padPackSelect");
            const packs = p.packs || [];
            const packIdsKey = packs.map(pk => pk.id).join("|");
            if (packIdsKey !== lastPackIdsKey) {
              lastPackIdsKey = packIdsKey;
              const packOptions = packs.map(pk => {
                const opt = document.createElement("option");
                opt.value = pk.id || "";
                opt.textContent = pk.name || "";
                return opt;
              });
              packEl.replaceChildren(...packOptions);
            }
            if (document.activeElement !== packEl) {
              packEl.value = p.activePackId;
            }

            const activeKey = normKey(p.currentKey);
            const lockedKey = p.lockedKey ? normKey(p.lockedKey) : null;
            const padKeysEl = document.getElementById("padKeys");
            const keyButtons = PAD_KEYS.map(k => {
              const isSel = (k === activeKey);
              const isLockedOut = (lockedKey !== null && k !== lockedKey);
              const isLockedTarget = (lockedKey !== null && k === lockedKey);
              let cls = "key-btn";
              if (isSel) cls += (p.isActive ? " active" : " selected");
              if (isLockedTarget) cls += " locked-target";
              if (isLockedOut) cls += " locked";
              const btn = document.createElement("button");
              btn.className = cls;
              btn.textContent = k;
              btn.disabled = isLockedOut;
              if (isLockedOut) {
                btn.title = "Locked to song key (" + lockedKey + ") while playing with LINK enabled";
              }
              btn.addEventListener("click", () => {
                if (isLockedOut) return;
                sendCmd({ type: "setPadKey", padKey: k });
              });
              return btn;
            });
            padKeysEl.replaceChildren(...keyButtons);

            const padSummaryEl = document.getElementById("padSummaryPill");
            if (padSummaryEl) {
              const activePack = packs.find(pk => pk.id === p.activePackId);
              const packLabel = (activePack && activePack.name) ? activePack.name : "Pad";
              padSummaryEl.textContent = packLabel + " • " + (activeKey || "--") + " • " + (p.isActive ? "ON" : "OFF");
              padSummaryEl.className = "summary-pill" + (p.isActive ? " pad-on" : "") + (collapsed.pad ? "" : " is-hidden");
            }

            if (padVolHFader && activeSlider !== "__pad__") {
              padVolHFader.setValue(p.volume);
            }
            if (padPanHFader && activeSlider !== "__padPan__") {
              const panVal = typeof p.pan === "number" ? p.pan : 0;
              padPanHFader.setValue(panVal);
            }
            document.getElementById("padMuteBtn").className = "mini-btn " + (p.isMuted ? "muted" : "");
            document.getElementById("padSoloBtn").className = "mini-btn " + (p.isSoloed ? "soloed" : "");
          }

          const setlistItems = s.setlist || [];
          const setCountPill = document.getElementById("setlistCountPill");
          if (setCountPill) setCountPill.textContent = String(setlistItems.length);
          const setRailLabel = document.getElementById("setlistRailLabel");
          if (setRailLabel) setRailLabel.textContent = "SETLIST • " + setlistItems.length;
          const setEl = document.getElementById("setlist");
          const setRows = setlistItems.map((item) => {
            const row = document.createElement("div");
            row.className = "setlist-item" + (item.isActive ? " active" : "");

            const leftCol = document.createElement("div");
            const titleEl = document.createElement("strong");
            titleEl.textContent = item.title || "";
            const artistEl = document.createElement("div");
            artistEl.className = "setlist-artist";
            artistEl.textContent = item.artist || "";
            leftCol.appendChild(titleEl);
            leftCol.appendChild(artistEl);

            const metaEl = document.createElement("div");
            metaEl.className = "setlist-meta";
            metaEl.textContent = `${fmtBpm(item.bpm)} BPM • ${item.musicalKey || ""}`;

            row.appendChild(leftCol);
            row.appendChild(metaEl);
            row.addEventListener("click", () => sendCmd({ type: "selectSong", songIndex: item.index }));
            return row;
          });
          setEl.replaceChildren(...setRows);

          renderMixer(s);
        }
        bindStaticControls();
        connect();
      </script>
    </body>
    </html>
    """
    }
}
