import Foundation

// MARK: - Embedded Simple Remote Web Client (Song Picker, Clock, Transport & Pad)

extension RemoteControlServer {
    static func buildSimpleRemoteWebClientHTML(cspNonce: String) -> String {
        """
    <!DOCTYPE html>
    <html lang="en">
    <head>
      <meta charset="utf-8" />
      <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no" />
      <title>PeanutButter Remote — Simple</title>
      <style>
        :root {
          color-scheme: dark;
          --bg: #0f1115;
          --card: #181b22;
          --border: #2a2f3a;
          --border-subtle: #222631;
          --well: #0c0e14;
          --accent: #35c46b;
          --accent-bright: #42ef7f;
          --blue: #3aa0ff;
          --red: #f04854;
          --amber: #f5a623;
          --cyan: #40bff2;
          --text: #f3f5f8;
          --muted: #8b93a6;
        }
        * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
        html, body {
          margin: 0;
          padding: 0;
          background: var(--bg);
          color: var(--text);
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
        }
        body {
          height: 100vh;
          height: 100dvh;
          min-height: 100vh;
          min-height: 100dvh;
          display: flex;
          flex-direction: column;
          overflow-x: hidden;
          overflow-y: auto;
        }
        ::-webkit-scrollbar { width: 8px; height: 8px; }
        ::-webkit-scrollbar-track { background: #12151c; border-radius: 999px; }
        ::-webkit-scrollbar-thumb { background: #303747; border-radius: 999px; border: 2px solid #12151c; }
        ::-webkit-scrollbar-thumb:hover { background: #434d63; }

        .header {
          display: flex;
          justify-content: space-between;
          align-items: center;
          gap: 10px;
          padding: 9px 14px;
          background: #14171d;
          border-bottom: 1px solid var(--border);
          flex-shrink: 0;
        }
        .header-left {
          display: flex;
          align-items: center;
          gap: 10px;
          min-width: 0;
        }
        .brand {
          font-weight: 800;
          font-size: 13px;
          letter-spacing: 0.45px;
          white-space: nowrap;
        }
        .setlist-name {
          font-size: 12px;
          font-weight: 600;
          color: var(--muted);
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .header-right {
          display: flex;
          align-items: center;
          gap: 8px;
          flex-shrink: 0;
        }
        .timeline-select {
          padding: 4px 8px;
          border-radius: 8px;
          border: 1px solid var(--border);
          background: #181b22;
          color: var(--text);
          font-size: 12px;
          font-weight: 700;
        }
        .badge {
          font-size: 11px;
          font-weight: 700;
          padding: 4px 9px;
          border-radius: 999px;
          background: #232834;
          color: var(--muted);
          white-space: nowrap;
          display: inline-flex;
          align-items: center;
          gap: 6px;
        }
        .badge::before {
          content: "";
          width: 7px;
          height: 7px;
          border-radius: 50%;
          background: #6c7382;
        }
        .badge.ok {
          background: rgba(53, 196, 107, 0.16);
          color: var(--accent);
        }
        .badge.ok::before {
          background: var(--accent);
        }

        .card {
          background: var(--card);
          border: 1px solid var(--border);
          border-radius: 12px;
        }
        .section-title {
          font-size: 11px;
          font-weight: 800;
          letter-spacing: 0.8px;
          color: var(--muted);
          text-transform: uppercase;
        }
        .pill-muted {
          background: #232834;
          color: var(--muted);
          border-radius: 999px;
          font-size: 11px;
          font-weight: 700;
          padding: 2px 8px;
          font-variant-numeric: tabular-nums;
        }
        .is-hidden { display: none !important; }

        #authCard {
          max-width: 380px;
          margin: 28px auto;
          padding: 16px;
        }
        input[type=password] {
          width: 100%;
          padding: 10px 12px;
          border-radius: 8px;
          border: 1px solid var(--border);
          background: #101218;
          color: var(--text);
          font-size: 14px;
          margin: 10px 0;
        }

        #mainUI {
          flex: 1;
          min-height: 0;
          width: 100%;
          max-width: 1320px;
          margin: 0 auto;
          padding: clamp(10px, 1.5dvh, 16px) 14px;
          display: grid;
          grid-template-columns: minmax(240px, 28%) minmax(0, 1fr);
          gap: clamp(10px, 1.5dvh, 14px);
          align-items: stretch;
          align-content: start;
        }

        /* Song Picker - Desktop / iPad Sidebar (locked to exact height of right column) */
        .sidebar-slot {
          position: relative;
          min-height: 0;
        }
        .sidebar-card {
          position: absolute;
          inset: 0;
          padding: 12px;
          display: flex;
          flex-direction: column;
          gap: 10px;
          overflow: hidden;
        }
        .sidebar-head {
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 8px;
        }
        #simpleSongList {
          display: flex;
          flex-direction: column;
          gap: 6px;
          overflow-y: auto;
          min-height: 0;
          scrollbar-width: none;
          -ms-overflow-style: none;
        }
        #simpleSongList::-webkit-scrollbar,
        #phoneSongDropdown::-webkit-scrollbar { display: none; }
        .song-item {
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 8px;
          padding: 10px 11px;
          border-radius: 10px;
          background: #1d212b;
          border: 1px solid transparent;
          cursor: pointer;
          transition: background 110ms ease, border-color 110ms ease;
        }
        .song-item:hover { background: #242936; }
        .song-item.active {
          background: rgba(53, 196, 107, 0.11);
          border-color: var(--accent);
        }
        .song-item-left { min-width: 0; }
        .song-item-title {
          font-size: 13.5px;
          font-weight: 700;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .song-item-sub {
          font-size: 11.5px;
          color: var(--muted);
          margin-top: 2px;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .song-key-pill {
          font-size: 11.5px;
          font-weight: 800;
          padding: 3px 8px;
          border-radius: 6px;
          background: #252a36;
          color: var(--muted);
          flex-shrink: 0;
        }
        .song-item.active .song-key-pill {
          background: rgba(53, 196, 107, 0.2);
          color: var(--accent);
        }

        /* Song Picker - Phone Compact Dropdown */
        #phonePickerCard {
          display: none;
          padding: 8px 10px;
          flex-direction: column;
          gap: 8px;
        }
        #phonePickerToggle {
          width: 100%;
          border: none;
          background: transparent;
          color: var(--text);
          padding: 0;
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 8px;
          text-align: left;
          cursor: pointer;
        }
        .phone-picker-left {
          display: flex;
          align-items: center;
          gap: 8px;
          min-width: 0;
        }
        .phone-picker-idx {
          font-size: 11px;
          font-weight: 800;
          color: var(--muted);
          background: #232834;
          padding: 2px 6px;
          border-radius: 5px;
          font-variant-numeric: tabular-nums;
          flex-shrink: 0;
        }
        .phone-picker-title {
          font-size: 13.5px;
          font-weight: 700;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .phone-picker-right {
          display: flex;
          align-items: center;
          gap: 6px;
          flex-shrink: 0;
        }
        .phone-chevron {
          width: 24px;
          height: 24px;
          border-radius: 6px;
          background: #222732;
          border: 1px solid var(--border);
          color: var(--muted);
          display: inline-flex;
          align-items: center;
          justify-content: center;
          font-size: 12px;
        }
        #phoneSongDropdown {
          display: flex;
          flex-direction: column;
          gap: 5px;
          padding-top: 8px;
          border-top: 1px solid var(--border-subtle);
          max-height: 240px;
          overflow-y: auto;
          scrollbar-width: none;
          -ms-overflow-style: none;
        }

        /* Right Main Stack */
        .main-stack {
          display: flex;
          flex-direction: column;
          gap: clamp(10px, 1.5dvh, 14px);
          height: clamp(490px, calc(100dvh - 76px), 680px);
          min-height: 0;
          width: 100%;
          min-width: 0;
        }

        /* Hero Song Clock Card */
        .clock-card {
          flex: 0 0 auto;
          padding: clamp(12px, 1.8dvh, 18px) 16px;
          display: flex;
          flex-direction: column;
          gap: clamp(8px, 1.2dvh, 12px);
        }
        .clock-head {
          display: flex;
          align-items: flex-start;
          justify-content: space-between;
          gap: 10px;
        }
        .clock-head-left { min-width: 0; }
        .clock-title-row {
          display: flex;
          flex-wrap: wrap;
          align-items: center;
          gap: 8px;
        }
        .song-title {
          margin: 0;
          font-size: 19px;
          font-weight: 800;
          letter-spacing: -0.01em;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
          max-width: 100%;
        }
        .key-hero-pill {
          font-size: 11.5px;
          font-weight: 800;
          padding: 2px 8px;
          border-radius: 6px;
          background: rgba(53, 196, 107, 0.16);
          color: var(--accent);
          border: 1px solid rgba(53, 196, 107, 0.35);
          white-space: nowrap;
        }
        .clock-meta-row {
          display: flex;
          flex-wrap: wrap;
          align-items: center;
          gap: 6px;
          margin-top: 4px;
          font-size: 12px;
          color: var(--muted);
        }
        .clock-meta-mono {
          font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
          font-variant-numeric: tabular-nums;
        }
        .clock-section-badge {
          font-weight: 700;
          color: var(--blue);
        }
        .state-pill {
          font-size: 11px;
          font-weight: 800;
          text-transform: uppercase;
          letter-spacing: 0.5px;
          padding: 4px 10px;
          border-radius: 999px;
          background: #232834;
          color: var(--muted);
          white-space: nowrap;
          flex-shrink: 0;
        }
        .state-pill.playing { background: rgba(53, 196, 107, 0.18); color: var(--accent); }
        .state-pill.fading { background: rgba(240, 72, 84, 0.2); color: #ff7a84; }
        .state-pill.click { background: rgba(64, 191, 242, 0.18); color: var(--cyan); }

        .clock-readout-row {
          display: flex;
          align-items: flex-end;
          justify-content: space-between;
          gap: 14px;
        }
        .clock-label {
          font-size: 11px;
          font-weight: 700;
          text-transform: uppercase;
          letter-spacing: 0.7px;
          color: var(--muted);
          margin-bottom: 2px;
        }
        .clock-elapsed {
          font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
          font-size: clamp(40px, 6.8dvh, 62px);
          font-weight: 800;
          line-height: 1;
          letter-spacing: -0.02em;
          font-variant-numeric: tabular-nums;
          color: var(--text);
        }
        .clock-secondary {
          display: flex;
          align-items: flex-end;
          gap: 20px;
        }
        .clock-sec-col { text-align: right; }
        .clock-rem {
          font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
          font-size: clamp(18px, 3dvh, 28px);
          font-weight: 700;
          line-height: 1;
          font-variant-numeric: tabular-nums;
          color: var(--blue);
        }
        .clock-total {
          font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
          font-size: clamp(18px, 3dvh, 28px);
          font-weight: 700;
          line-height: 1;
          font-variant-numeric: tabular-nums;
          color: var(--muted);
        }
        .prog-track {
          position: relative;
          width: 100%;
          height: 18px;
          border-radius: 6px;
          background: var(--well);
          border: 1px solid var(--border);
          overflow: hidden;
        }
        .prog-sections {
          position: absolute;
          inset: 0;
          pointer-events: none;
        }
        .prog-seg {
          position: absolute;
          top: 0;
          bottom: 0;
          display: flex;
          align-items: center;
          justify-content: center;
          padding: 0 3px;
          overflow: hidden;
          font-size: 9.5px;
          font-weight: 800;
          letter-spacing: 0.2px;
          color: rgba(243, 245, 248, 0.88);
          white-space: nowrap;
          border-left: 1px solid rgba(255, 255, 255, 0.16);
          box-sizing: border-box;
        }
        .prog-seg:first-child { border-left: none; }
        .prog-seg.active { color: #ffffff; }
        .prog-seg.queued { box-shadow: inset 0 0 0 1.5px #40D9FF; }
        .prog-fill {
          position: absolute;
          top: 0;
          bottom: 0;
          left: 0;
          width: 0%;
          background: rgba(255, 255, 255, 0.14);
          pointer-events: none;
        }
        .prog-needle {
          position: absolute;
          top: 0;
          bottom: 0;
          left: 0%;
          width: 2px;
          background: #ffffff;
          box-shadow: 0 0 4px rgba(0, 0, 0, 0.7);
          transform: translateX(-50%);
          pointer-events: none;
        }

        /* Oversized Transport Card (Double-height Play + Equal 2x2 Secondary Controls) */
        .transport-card {
          flex: 1 1 0;
          min-height: 118px;
          padding: 12px;
          display: flex;
        }
        .transport-grid {
          flex: 1;
          width: 100%;
          height: 100%;
          display: grid;
          grid-template-columns: 1.5fr 1fr 1fr;
          grid-template-rows: 1fr 1fr;
          gap: 10px;
        }
        button.ctrl-btn {
          border: 1px solid var(--border);
          border-radius: 10px;
          font-weight: 800;
          font-size: 13.5px;
          color: var(--text);
          background: #232834;
          cursor: pointer;
          transition: transform 80ms ease, background 120ms ease, border-color 120ms ease;
          user-select: none;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          gap: 8px;
          height: 100%;
          min-height: 46px;
          padding: 8px 10px;
        }
        button.ctrl-btn:hover:not(:disabled) { background: #2c3342; }
        button.ctrl-btn:active:not(:disabled) { transform: scale(0.98); }
        button.ctrl-btn:disabled { opacity: 0.4; cursor: not-allowed; }
        button.play-slot {
          grid-row: 1 / span 2;
          height: 100%;
          min-height: 100px;
          font-size: clamp(18px, 2.8dvh, 24px);
          letter-spacing: 0.6px;
          background: var(--accent);
          border-color: var(--accent);
          color: #09140d;
        }
        button.play-slot:hover:not(:disabled) { background: #3fd679; }
        button.play-slot.playing {
          background: var(--amber);
          border-color: var(--amber);
          color: #161005;
        }
        button.play-slot.playing:hover:not(:disabled) { background: #f8b33c; }
        button.stop-click {
          background: rgba(64, 191, 242, 0.18);
          color: var(--cyan);
          border-color: rgba(64, 191, 242, 0.55);
        }
        button.fade-btn {
          background: rgba(240, 72, 84, 0.16);
          border-color: rgba(240, 72, 84, 0.4);
          color: #ff7a84;
        }
        button.fade-btn:hover:not(:disabled) { background: rgba(240, 72, 84, 0.26); }
        button.fade-btn.fading {
          background: var(--red);
          border-color: var(--red);
          color: #fff;
          box-shadow: 0 0 16px rgba(240, 72, 84, 0.4);
        }

        /* Pad Player Card */
        .pad-card {
          flex: 1.3 1 0;
          min-height: 185px;
          padding: 12px;
          display: flex;
          flex-direction: column;
          gap: clamp(8px, 1.3dvh, 12px);
        }
        .pad-header {
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 8px;
        }
        .pad-head-left {
          display: flex;
          align-items: center;
          gap: 8px;
          min-width: 0;
          flex: 1;
        }
        select.pad-select {
          flex: 1;
          min-width: 100px;
          max-width: 220px;
          padding: 6px 9px;
          border-radius: 8px;
          border: 1px solid var(--border);
          background: #101218;
          color: var(--text);
          font-size: 12.5px;
          font-weight: 600;
        }
        .pad-actions { display: flex; gap: 6px; flex-shrink: 0; }
        .pad-link {
          padding: 6px 12px;
          font-size: 12px;
          font-weight: 800;
          background: #1d2028;
          color: #8b93a6;
          border: 1px solid #303644;
          border-radius: 8px;
          cursor: pointer;
        }
        .pad-link.linked {
          background: rgba(53, 196, 107, 0.14);
          color: var(--accent-bright);
          border-color: rgba(53, 196, 107, 0.55);
        }
        .pad-fire {
          padding: 6px 16px;
          font-size: 12px;
          font-weight: 800;
          letter-spacing: 0.6px;
          background: #1d2028;
          color: var(--accent-bright);
          border: 1.5px solid #303644;
          border-radius: 8px;
          cursor: pointer;
        }
        .pad-fire.active {
          background: rgba(53, 196, 107, 0.18);
          border-color: var(--accent);
          box-shadow: 0 0 12px rgba(53, 196, 107, 0.25);
        }
        .keys-grid {
          flex: 1;
          min-height: 84px;
          display: grid;
          grid-template-columns: repeat(6, 1fr);
          grid-template-rows: 1fr 1fr;
          gap: 6px;
        }
        .key-btn {
          height: 100%;
          padding: 8px 4px;
          font-size: clamp(12.5px, 1.9dvh, 15px);
          font-weight: 700;
          background: #20242d;
          border: 1px solid #303644;
          border-radius: 8px;
          color: var(--text);
          cursor: pointer;
        }
        .key-btn.selected {
          border-color: rgba(255, 255, 255, 0.45);
          background: #29303f;
        }
        .key-btn.active {
          background: rgba(53, 196, 107, 0.2);
          color: var(--accent-bright);
          border-color: var(--accent);
          box-shadow: 0 0 10px rgba(53, 196, 107, 0.22);
        }
        .key-btn.locked-target {
          border-color: rgba(53, 196, 107, 0.7);
        }
        .key-btn.locked {
          opacity: 0.28;
          background: #161920;
          color: #697080;
          cursor: not-allowed;
        }

        /* Cap-Only Horizontal Pad Volume Fader + Stereo VU */
        .pad-vol-row {
          display: flex;
          align-items: center;
          gap: 10px;
        }
        .pad-vol-col {
          flex: 1;
          display: flex;
          flex-direction: column;
          gap: 3px;
          min-width: 0;
        }
        .pad-vol-val {
          font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
          font-size: 11.5px;
          font-weight: 700;
          color: var(--muted);
          width: 48px;
          text-align: right;
          font-variant-numeric: tabular-nums;
          flex-shrink: 0;
        }
        .hfader-well {
          position: relative;
          width: 100%;
          height: 24px;
          display: flex;
          align-items: center;
          touch-action: pan-y;
          user-select: none;
        }
        .hfader-track {
          position: relative;
          width: 100%;
          height: 5px;
          border-radius: 999px;
          background: var(--well);
          border: 1px solid #242936;
          pointer-events: none;
        }
        .hfader-fill {
          position: absolute;
          top: 0; bottom: 0; left: 0;
          border-radius: 999px;
          background: var(--accent);
          pointer-events: none;
        }
        .hfader-tick {
          position: absolute;
          top: -3px; bottom: -3px; left: 80%;
          width: 1px;
          background: rgba(255, 255, 255, 0.28);
          pointer-events: none;
        }
        .hfader-cap {
          position: absolute;
          top: 50%;
          width: 18px;
          height: 20px;
          transform: translate(-50%, -50%);
          left: calc(var(--p, 0.8) * (100% - 18px) + 9px);
          border-radius: 5px;
          pointer-events: auto;
          touch-action: none;
          cursor: ew-resize;
          background: linear-gradient(to bottom, #4e5668, #2e3442 60%, #222631);
          border: 1px solid rgba(255, 255, 255, 0.34);
          box-shadow: 0 1px 4px rgba(0, 0, 0, 0.65);
          display: flex;
          align-items: center;
          justify-content: center;
        }
        .hfader-cap::after { content: ""; position: absolute; inset: -8px -6px; }
        .hfader-cap-line {
          width: 2px;
          height: 11px;
          border-radius: 1px;
          background: var(--accent-bright);
        }
        .hfader-cap.grabbing {
          border-color: var(--blue);
          box-shadow: 0 0 0 2px rgba(58, 160, 255, 0.35), 0 2px 6px rgba(0, 0, 0, 0.75);
        }
        .vu-hpair { display: flex; flex-direction: column; gap: 2px; width: 100%; }
        .vu-hbar {
          position: relative;
          width: 100%;
          height: 3.5px;
          border-radius: 2px;
          overflow: hidden;
          background: linear-gradient(to right, #2ad468 0%, #35c46b 68%, #f5b923 86%, #f04854 100%);
        }
        .vu-hmask {
          position: absolute;
          inset: 0;
          background: #10131a;
          transform-origin: right center;
          transform: scaleX(1);
          will-change: transform;
        }

        /* Viewport-Adaptive Phone Layout (edge-to-edge, auto-sized to display height) */
        @media (max-width: 759px) {
          body { height: auto; min-height: 100vh; min-height: 100dvh; }
          .header { padding: 8px 10px; }
          .setlist-name { display: none; }
          #mainUI {
            display: flex;
            flex-direction: column;
            align-items: stretch;
            flex: 1 1 auto;
            min-height: 0;
            width: 100%;
            max-width: 100%;
            padding: 8px 10px calc(10px + env(safe-area-inset-bottom, 0px));
            gap: clamp(8px, 1.2dvh, 12px);
          }
          .sidebar-slot { display: none; }
          #phonePickerCard {
            display: flex;
            width: 100%;
            flex: 0 0 auto;
            padding: 10px 12px;
          }
          #phoneSongDropdown {
            position: static;
            max-height: 42dvh;
            overflow-y: auto;
          }
          .main-stack {
            height: auto;
            flex: 1 1 auto;
            min-height: 0;
            width: 100%;
            gap: clamp(8px, 1.2dvh, 12px);
          }
          .clock-card {
            width: 100%;
            flex: 0 0 auto;
            padding: clamp(10px, 1.5dvh, 14px) 12px;
            gap: 8px;
          }
          .clock-title-row, .clock-artist, .clock-artist-dot { display: none; }
          .clock-meta-row { margin-top: 0; }
          .clock-elapsed { font-size: clamp(36px, 5.8dvh, 48px); }
          .clock-secondary { gap: 14px; }
          .clock-rem, .clock-total { font-size: clamp(16px, 2.4dvh, 21px); }
          .transport-card {
            width: 100%;
            flex: 1 1 0;
            min-height: 112px;
            max-height: 200px;
            padding: 9px;
            display: flex;
          }
          .transport-grid {
            grid-template-columns: 1.15fr 1fr 1fr;
            gap: 8px;
            flex: 1;
            width: 100%;
            height: 100%;
          }
          button.ctrl-btn { height: 100%; min-height: 44px; font-size: 13px; padding: 6px 8px; }
          button.play-slot { height: 100%; min-height: 94px; font-size: clamp(17px, 2.6dvh, 21px); }
          .pad-card {
            width: 100%;
            flex: 1.3 1 0;
            min-height: 178px;
            max-height: 280px;
            padding: 10px;
            gap: clamp(7px, 1.1dvh, 12px);
          }
          .keys-grid { flex: 1; gap: 6px; grid-template-rows: 1fr 1fr; }
          .key-btn { height: 100%; padding: 6px 2px; font-size: clamp(12px, 1.9dvh, 15px); }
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
        .offline-title { font-size: 16px; font-weight: 700; color: #FFFFFF; }
        .offline-desc { font-size: 12.5px; line-height: 1.48; color: #A0A7B4; }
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
        }
        .retry-btn:hover { background: #343842; }
      </style>
    </head>
    <body>
      <div class="header">
        <div class="header-left">
          <span class="brand">PEANUTBUTTER REMOTE</span>
          <span id="setlistName" class="setlist-name"></span>
        </div>
        <div class="header-right">
          <select id="viewModeSelect" class="timeline-select" aria-label="Remote Layout" title="Switch layout">
            <option value="console">Console</option>
            <option value="classic">Classic</option>
            <option value="simple" selected>Simple</option>
          </select>
          <div id="conn" class="badge">Connecting...</div>
        </div>
      </div>

      <div id="authCard" class="card" style="display:none;">
        <div class="section-title">Password Required</div>
        <input id="pwInput" type="password" placeholder="Enter remote password..." />
        <button id="unlockBtn" type="button" class="ctrl-btn play-slot" style="width:100%;min-height:44px;font-size:14px;">Unlock Remote</button>
        <div id="authErr" style="color:#ff7a84;font-size:12px;margin-top:8px;"></div>
      </div>

      <div id="mainUI">
        <!-- Desktop / iPad Setlist Sidebar -->
        <div class="sidebar-slot">
          <div class="card sidebar-card">
            <div class="sidebar-head">
              <span class="section-title">Setlist</span>
              <span id="setlistCount" class="pill-muted">0 Songs</span>
            </div>
            <div id="simpleSongList"></div>
          </div>
        </div>

        <!-- Phone Compact Song Picker -->
        <div id="phonePickerCard" class="card">
          <button id="phonePickerToggle" type="button" aria-expanded="false">
            <span class="phone-picker-left">
              <span id="phonePickerIdx" class="phone-picker-idx">0/0</span>
              <span id="phonePickerTitle" class="phone-picker-title">No Song Loaded</span>
            </span>
            <span class="phone-picker-right">
              <span id="phonePickerKey" class="song-key-pill">--</span>
              <span id="phonePickerChevron" class="phone-chevron">&#9662;</span>
            </span>
          </button>
          <div id="phoneSongDropdown" class="is-hidden"></div>
        </div>

        <!-- Main Column: Clock + Oversized Transport + Pad -->
        <div class="main-stack">
          <div class="card clock-card">
            <div class="clock-head">
              <div class="clock-head-left">
                <div class="clock-title-row">
                  <h1 id="songTitle" class="song-title">No Song Loaded</h1>
                  <span id="songKeyPill" class="key-hero-pill">Key --</span>
                </div>
                <div class="clock-meta-row">
                  <span id="songArtist" class="clock-artist"></span>
                  <span id="songArtistDot" class="clock-artist-dot">&bull;</span>
                  <span id="songBpm" class="clock-meta-mono">-- BPM &bull; 4/4</span>
                  <span>&bull;</span>
                  <span id="songSectionBadge" class="clock-section-badge"></span>
                </div>
              </div>
              <span id="transportStatePill" class="state-pill">Stopped</span>
            </div>

            <div class="clock-readout-row">
              <div>
                <div class="clock-label">Elapsed</div>
                <div id="clockElapsed" class="clock-elapsed">00:00</div>
              </div>
              <div class="clock-secondary">
                <div class="clock-sec-col">
                  <div class="clock-label">Remaining</div>
                  <div id="clockRemaining" class="clock-rem">-00:00</div>
                </div>
                <div class="clock-sec-col">
                  <div class="clock-label">Total</div>
                  <div id="clockTotal" class="clock-total">00:00</div>
                </div>
              </div>
            </div>

            <div id="clockProgressTrack" class="prog-track">
              <div id="clockProgressSections" class="prog-sections"></div>
              <div id="clockProgressFill" class="prog-fill"></div>
              <div id="clockProgressNeedle" class="prog-needle"></div>
            </div>
          </div>

          <div class="card transport-card">
            <div class="transport-grid">
              <button id="playBtn" type="button" class="ctrl-btn play-slot">PLAY</button>
              <button id="rtzBtn" type="button" class="ctrl-btn">RTZ</button>
              <button id="fadeBtn" type="button" class="ctrl-btn fade-btn">FADE</button>
              <button id="prevSongBtn" type="button" class="ctrl-btn">Prev Song</button>
              <button id="nextSongBtn" type="button" class="ctrl-btn">Next Song</button>
            </div>
          </div>

          <div class="card pad-card">
            <div class="pad-header">
              <div class="pad-head-left">
                <span class="section-title">Pad</span>
                <select id="padPackSelect" class="pad-select" aria-label="Pad Pack"></select>
              </div>
              <div class="pad-actions">
                <button id="padLinkBtn" type="button" class="pad-link">LINK</button>
                <button id="padFireBtn" type="button" class="pad-fire">PAD</button>
              </div>
            </div>

            <div id="padKeys" class="keys-grid"></div>

            <div class="pad-vol-row">
              <span class="section-title">Vol</span>
              <div class="pad-vol-col">
                <div id="padVolSlot"></div>
                <div class="vu-hpair">
                  <div class="vu-hbar"><div id="padMeterL" class="vu-hmask"></div></div>
                  <div class="vu-hbar"><div id="padMeterR" class="vu-hmask"></div></div>
                </div>
              </div>
              <span id="padVolVal" class="pad-vol-val">0.0 dB</span>
            </div>
          </div>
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
          if (location.search.includes("view=simple")) {
            localStorage.setItem("pb_remote_view_mode", "simple");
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
          s.appendChild(mk("line", { x1: 1, y1: 1, x2: 23, y2: 23 }));
          s.appendChild(mk("path", { d: "M16.72 11.06A10.94 10.94 0 0 1 19 12.55" }));
          s.appendChild(mk("path", { d: "M5 12.55a10.94 10.94 0 0 1 5.17-2.39" }));
          s.appendChild(mk("path", { d: "M10.71 5.05A16 16 0 0 1 22.58 9" }));
          s.appendChild(mk("path", { d: "M1.42 9a15.91 15.91 0 0 1 4.7-2.88" }));
          s.appendChild(mk("path", { d: "M8.53 16.11a6 6 0 0 1 6.95 0" }));
          s.appendChild(mk("line", { x1: 12, y1: 20, x2: 12.01, y2: 20 }));
          offlineIconHostEl.replaceChildren(s);
        }

        const viewModeSel = document.getElementById("viewModeSelect");
        if (viewModeSel) {
          viewModeSel.value = "simple";
          viewModeSel.addEventListener("change", (ev) => {
            const next = ev.target.value;
            try { localStorage.setItem("pb_remote_view_mode", next); } catch (_) {}
            if (next === "console" || next === "classic") {
              isIntentionalUnload = true;
              if (offlineShowTimer) { clearTimeout(offlineShowTimer); offlineShowTimer = null; }
              if (retryTimer) { clearTimeout(retryTimer); retryTimer = null; }
              location.replace("/?view=" + next);
            }
          });
        }

        window.addEventListener("beforeunload", () => {
          isIntentionalUnload = true;
          if (offlineShowTimer) { clearTimeout(offlineShowTimer); offlineShowTimer = null; }
          if (retryTimer) { clearTimeout(retryTimer); retryTimer = null; }
        });

        const PAD_KEYS = ["Db", "Eb", "Gb", "Ab", "Bb", "B", "C", "D", "E", "F", "G", "A"];
        let ws = null;
        let lastState = null;
        let playheadBaseTime = 0;
        let playheadBasePerf = performance.now();
        let rafId = null;
        let activeSlider = null;
        let lastSliderAt = 0;
        let lastPackIdsKey = "";
        let defaultFaderLevel = 0.80;
        let padVolHFader = null;
        let tapState = {};
        let phonePickerOpen = false;

        function fmtClock(t) {
          t = Math.max(0, Math.floor(t || 0));
          return String(Math.floor(t / 60)).padStart(2, "0") + ":" + String(t % 60).padStart(2, "0");
        }
        function fmtBpm(v) {
          const n = Number(v);
          if (!Number.isFinite(n) || n <= 0) return "--";
          const rounded = Math.round(n * 100) / 100;
          return Number.isInteger(rounded) ? String(rounded) : rounded.toFixed(2).replace(/0$/, "");
        }
        function fmtLevelPct(v) {
          const val = Math.max(0, Math.min(1, v || 0));
          if (val <= 0.01) return "-inf";
          if (Math.abs(val - 0.80) < 0.015) return "0.0 dB";
          return Math.round(val * 100) + "%";
        }
        function normKey(k) {
          const map = { "C#": "Db", "D#": "Eb", "F#": "Gb", "G#": "Ab", "A#": "Bb" };
          return map[k] || k;
        }
        function throttledSlider(fn) {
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
        function setHMask(el, pct) {
          if (!el) return;
          const p = Math.max(0, Math.min(100, pct || 0));
          el.style.transform = "scaleX(" + ((100 - p) / 100).toFixed(3) + ")";
        }

        function createHorizontalFader(opts) {
          const well = document.createElement("div");
          well.className = "hfader-well";
          const track = document.createElement("div");
          track.className = "hfader-track";
          const fill = document.createElement("div");
          fill.className = "hfader-fill";
          const tick = document.createElement("div");
          tick.className = "hfader-tick";
          track.appendChild(fill);
          track.appendChild(tick);

          const cap = document.createElement("div");
          cap.className = "hfader-cap";
          const capLine = document.createElement("div");
          capLine.className = "hfader-cap-line";
          cap.appendChild(capLine);

          well.appendChild(track);
          well.appendChild(cap);

          let currentVal = typeof opts.initialValue === "number" ? opts.initialValue : 0.80;
          function setValue(val) {
            const clamped = Math.max(0, Math.min(1, val || 0));
            currentVal = clamped;
            cap.style.setProperty("--p", String(clamped));
            fill.style.width = (clamped * 100).toFixed(2) + "%";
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
            const travel = Math.max(12, rect.width - 18);
            const raw = drag.startVal + (dx / travel);
            const snapped = Math.max(0, Math.min(1, Math.round(raw / 0.005) * 0.005));
            setValue(snapped);
            throttledSlider(() => opts.onInput(snapped));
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
                setValue(defaultFaderLevel);
                opts.onReset();
              } else {
                tapState[opts.sliderKey] = { lastTap: now };
              }
              return;
            }
            opts.onCommit(currentVal);
          });
          cap.addEventListener("pointercancel", () => {
            drag = null;
            cap.classList.remove("grabbing");
            activeSlider = null;
          });
          return { well, setValue };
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
          const track = document.getElementById("clockProgressTrack");
          const host = document.getElementById("clockProgressSections");
          if (!track || !host || !s) return;
          const sections = s.sections || [];
          const dur = Math.max(0.01, s.duration || 0.01);
          const trackW = track.getBoundingClientRect().width || 320;
          const nodes = [];
          for (let i = 0; i < sections.length; i++) {
            const sec = sections[i];
            const start = Math.max(0, Math.min(dur, sec.startTime || 0));
            const end = Math.max(start, Math.min(dur, sec.endTime || dur));
            const leftPct = (start / dur) * 100;
            const widthPct = Math.max(0, ((end - start) / dur) * 100);
            if (widthPct <= 0.05) continue;
            const pxW = (widthPct / 100) * trackW;
            const col = sec.colorHex || "#40BFEF";
            const seg = document.createElement("div");
            seg.className = "prog-seg" + (sec.isActive ? " active" : "") + (sec.isQueued ? " queued" : "");
            seg.style.left = leftPct.toFixed(3) + "%";
            seg.style.width = widthPct.toFixed(3) + "%";
            seg.style.background = hexToRgba(col, sec.isQueued ? 0.55 : (sec.isActive ? 0.52 : 0.28));
            seg.title = sec.name || "";
            if (pxW >= 64) {
              seg.textContent = sec.name || "";
            } else if (pxW >= 22) {
              seg.textContent = (sec.abbreviation && sec.abbreviation.trim()) ? sec.abbreviation.trim() : (sec.name || "");
            }
            nodes.push(seg);
          }
          host.replaceChildren(...nodes);
        }

        function updateClockUI(curTime) {
          const s = lastState;
          if (!s) return;
          const dur = Math.max(0, s.duration || 0);
          const rem = Math.max(0, dur - curTime);
          const pct = dur > 0 ? Math.max(0, Math.min(100, (curTime / dur) * 100)) : 0;
          document.getElementById("clockElapsed").textContent = fmtClock(curTime);
          document.getElementById("clockRemaining").textContent = "-" + fmtClock(rem);
          document.getElementById("clockTotal").textContent = fmtClock(dur);
          document.getElementById("clockProgressFill").style.width = pct.toFixed(2) + "%";
          const needle = document.getElementById("clockProgressNeedle");
          if (needle) needle.style.left = pct.toFixed(2) + "%";
          const sections = s.sections || [];
          const activeSec = sections.find((sec) => curTime >= sec.startTime && curTime < sec.endTime) || sections.find((sec) => sec.isActive);
          if (activeSec) {
            document.getElementById("songSectionBadge").textContent = activeSec.name || "";
          }
        }

        function stopClockLoop() {
          if (rafId !== null) {
            cancelAnimationFrame(rafId);
            rafId = null;
          }
        }
        function startClockLoop() {
          if (rafId !== null) return;
          function tick() {
            if (!lastState || !lastState.isPlaying) {
              rafId = null;
              return;
            }
            updateClockUI(currentDisplayTime());
            rafId = requestAnimationFrame(tick);
          }
          rafId = requestAnimationFrame(tick);
        }

        function syncTransportLabels() {
          const isPhone = window.innerWidth <= 759;
          document.getElementById("prevSongBtn").textContent = isPhone ? "← Prev" : "← Prev Song";
          document.getElementById("nextSongBtn").textContent = isPhone ? "Next →" : "Next Song →";
        }

        function syncPhonePickerVisibility() {
          const dd = document.getElementById("phoneSongDropdown");
          const chev = document.getElementById("phonePickerChevron");
          const toggle = document.getElementById("phonePickerToggle");
          if (dd) dd.classList.toggle("is-hidden", !phonePickerOpen);
          if (chev) chev.textContent = phonePickerOpen ? "▴" : "▾";
          if (toggle) toggle.setAttribute("aria-expanded", phonePickerOpen ? "true" : "false");
        }

        function buildSongRows(list, closePhoneOnPick) {
          return list.map((item) => {
            const row = document.createElement("div");
            row.className = "song-item" + (item.isActive ? " active" : "");

            const left = document.createElement("div");
            left.className = "song-item-left";
            const title = document.createElement("div");
            title.className = "song-item-title";
            title.textContent = item.title || "";
            const sub = document.createElement("div");
            sub.className = "song-item-sub";
            const artist = item.artist ? (item.artist + " • ") : "";
            sub.textContent = artist + fmtBpm(item.bpm) + " BPM";
            left.appendChild(title);
            left.appendChild(sub);

            const keyPill = document.createElement("span");
            keyPill.className = "song-key-pill";
            keyPill.textContent = item.musicalKey || "--";

            row.appendChild(left);
            row.appendChild(keyPill);
            row.addEventListener("click", () => {
              sendCmd({ type: "selectSong", songIndex: item.index });
              if (closePhoneOnPick) {
                phonePickerOpen = false;
                syncPhonePickerVisibility();
              }
            });
            return row;
          });
        }

        function applyMeters(m) {
          if (!m) return;
          const pad = m.pad || [0, 0];
          setHMask(document.getElementById("padMeterL"), pad[0]);
          setHMask(document.getElementById("padMeterR"), pad[1]);
        }

        function render(s) {
          if (typeof s.defaultFaderLevel === "number") defaultFaderLevel = s.defaultFaderLevel;

          document.getElementById("setlistName").textContent = s.setlistName || "";
          document.getElementById("songTitle").textContent = s.songTitle || "Untitled";
          document.getElementById("songKeyPill").textContent = "Key " + (s.musicalKey || "--");
          const artistEl = document.getElementById("songArtist");
          const artistDot = document.getElementById("songArtistDot");
          artistEl.textContent = s.artist || "";
          artistDot.classList.toggle("is-hidden", !(s.artist && s.artist.length > 0));
          const tsNum = s.timeSignatureNumerator || 4;
          const tsDen = s.timeSignatureDenominator || 4;
          document.getElementById("songBpm").textContent = fmtBpm(s.bpm) + " BPM • " + tsNum + "/" + tsDen;

          const sections = s.sections || [];
          const activeSec = sections.find((sec) => sec.isActive);
          document.getElementById("songSectionBadge").textContent = activeSec ? (activeSec.name || "") : "";

          const statePill = document.getElementById("transportStatePill");
          if (s.isFadedOut) {
            statePill.textContent = "Faded Out";
            statePill.className = "state-pill fading";
          } else if (s.isPlaying) {
            statePill.textContent = "Playing";
            statePill.className = "state-pill playing";
          } else if (s.isPostSongClickActive) {
            statePill.textContent = "Click";
            statePill.className = "state-pill click";
          } else {
            statePill.textContent = "Stopped";
            statePill.className = "state-pill";
          }

          const playBtn = document.getElementById("playBtn");
          playBtn.textContent = s.isPlaying ? "PAUSE" : "PLAY";
          playBtn.className = "ctrl-btn play-slot" + (s.isPlaying ? " playing" : "");

          const rtzBtn = document.getElementById("rtzBtn");
          if (s.isPostSongClickActive && !s.isPlaying) {
            rtzBtn.textContent = "STOP";
            rtzBtn.className = "ctrl-btn stop-click";
          } else {
            rtzBtn.textContent = "RTZ";
            rtzBtn.className = "ctrl-btn";
          }

          const fadeBtn = document.getElementById("fadeBtn");
          fadeBtn.className = "ctrl-btn fade-btn" + (s.isFadedOut ? " fading" : "");

          const setlist = s.setlist || [];
          const curIdx = typeof s.currentSongIndex === "number" ? s.currentSongIndex : 0;
          document.getElementById("prevSongBtn").disabled = (setlist.length === 0 || curIdx <= 0);
          document.getElementById("nextSongBtn").disabled = (setlist.length === 0 || curIdx >= setlist.length - 1);

          document.getElementById("setlistCount").textContent = setlist.length + (setlist.length === 1 ? " Song" : " Songs");
          document.getElementById("phonePickerIdx").textContent = setlist.length > 0 ? ((curIdx + 1) + "/" + setlist.length) : "0/0";
          document.getElementById("phonePickerTitle").textContent = s.songTitle || "No Song Loaded";
          document.getElementById("phonePickerKey").textContent = s.musicalKey || "--";

          document.getElementById("simpleSongList").replaceChildren(...buildSongRows(setlist, false));
          document.getElementById("phoneSongDropdown").replaceChildren(...buildSongRows(setlist, true));

          if (s.pad) {
            const p = s.pad;
            const fireBtn = document.getElementById("padFireBtn");
            fireBtn.className = "pad-fire" + (p.isActive ? " active" : "");
            fireBtn.textContent = "PAD";
            const linkBtn = document.getElementById("padLinkBtn");
            linkBtn.className = "pad-link" + (p.isLinked ? " linked" : "");

            const packEl = document.getElementById("padPackSelect");
            const packs = p.packs || [];
            const packIdsKey = packs.map((pk) => pk.id).join("|");
            if (packIdsKey !== lastPackIdsKey) {
              lastPackIdsKey = packIdsKey;
              packEl.replaceChildren(...packs.map((pk) => {
                const opt = document.createElement("option");
                opt.value = pk.id || "";
                opt.textContent = pk.name || "";
                return opt;
              }));
            }
            if (document.activeElement !== packEl) {
              packEl.value = p.activePackId;
            }

            const activeKey = normKey(p.currentKey);
            const lockedKey = p.lockedKey ? normKey(p.lockedKey) : null;
            const keyButtons = PAD_KEYS.map((k) => {
              const isSel = (k === activeKey);
              const isLockedOut = (lockedKey !== null && k !== lockedKey);
              const isLockedTarget = (lockedKey !== null && k === lockedKey);
              let cls = "key-btn";
              if (isSel) cls += (p.isActive ? " active" : " selected");
              if (isLockedTarget) cls += " locked-target";
              if (isLockedOut) cls += " locked";
              const btn = document.createElement("button");
              btn.type = "button";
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
            document.getElementById("padKeys").replaceChildren(...keyButtons);

            if (padVolHFader && activeSlider !== "__pad__") {
              padVolHFader.setValue(p.volume);
            }
          }

          renderProgressSections(s);
          updateClockUI(s.currentTime || 0);
          if (s.isPlaying) {
            startClockLoop();
          } else {
            stopClockLoop();
          }
        }

        function bindStaticControls() {
          padVolHFader = createHorizontalFader({
            sliderKey: "__pad__",
            initialValue: 0.80,
            onUiUpdate: (v) => {
              const valEl = document.getElementById("padVolVal");
              if (valEl) valEl.textContent = fmtLevelPct(v);
            },
            onInput: (v) => sendCmd({ type: "setPadVolume", volume: v }),
            onCommit: (v) => sendCmd({ type: "setPadVolume", volume: v }),
            onReset: () => sendCmd({ type: "setPadVolume", volume: defaultFaderLevel })
          });
          document.getElementById("padVolSlot").replaceChildren(padVolHFader.well);

          document.getElementById("pwInput").addEventListener("keydown", (ev) => {
            if (ev.key === "Enter") submitAuth();
          });
          document.getElementById("unlockBtn").addEventListener("click", submitAuth);

          document.getElementById("phonePickerToggle").addEventListener("click", () => {
            phonePickerOpen = !phonePickerOpen;
            syncPhonePickerVisibility();
          });

          document.getElementById("playBtn").addEventListener("click", () => sendCmd({ type: "playPause" }));
          document.getElementById("rtzBtn").addEventListener("click", () => sendCmd({ type: "rtz" }));
          document.getElementById("fadeBtn").addEventListener("click", () => sendCmd({ type: "fade" }));
          document.getElementById("prevSongBtn").addEventListener("click", () => sendCmd({ type: "prevSong" }));
          document.getElementById("nextSongBtn").addEventListener("click", () => sendCmd({ type: "nextSong" }));

          document.getElementById("padLinkBtn").addEventListener("click", () => sendCmd({ type: "togglePadLink" }));
          document.getElementById("padFireBtn").addEventListener("click", () => sendCmd({ type: "togglePad" }));
          document.getElementById("padPackSelect").addEventListener("change", (ev) => {
            sendCmd({ type: "setPadPack", padPackId: ev.target.value });
          });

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

          syncTransportLabels();
          window.addEventListener("resize", () => {
            syncTransportLabels();
            if (lastState) renderProgressSections(lastState);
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
            stopClockLoop();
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
              applyMeters(msg);
              return;
            }
            if (msg.type !== "state") return;
            document.getElementById("authCard").style.display = "none";
            document.getElementById("mainUI").style.display = "";
            lastState = msg;
            playheadBaseTime = msg.currentTime || 0;
            playheadBasePerf = performance.now();
            render(msg);
          };
        }

        bindStaticControls();
        connect();
      </script>
    </body>
    </html>
    """
    }
}
