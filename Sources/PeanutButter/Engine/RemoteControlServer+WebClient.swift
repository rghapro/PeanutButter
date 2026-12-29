import Foundation

// MARK: - Embedded Responsive HTML5/JS Full-Fidelity Console Web Client

extension RemoteControlServer {
    static var remoteWebClientHTML: String {
        buildRemoteWebClientHTML(cspNonce: "static")
    }

    static func buildRemoteWebClientHTML(cspNonce: String) -> String {
        """
    <!DOCTYPE html>
    <html lang="en">
    <head>
      <meta charset="utf-8" />
      <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover" />
      <title>PeanutButter Remote</title>
      <style>
        :root {
          color-scheme: dark;
          --chrome: #1C1E21;
          --box: #14171A;
          --box-border: rgba(0, 0, 0, 0.68);
          --wave-bg: #0D0F12;
          --wave-div: #242424;
          --well: #0F1214;
          --strip: #17191B;
          --strip-div: #26282B;
          --dock: #14171A;
          --master-bg: #16181A;
          --rail-btn: #262626;
          --rail-btn-hover: #303236;
          --rail-border: rgba(255, 255, 255, 0.08);
          --emerald: #40E073;
          --emerald-rest: #35D068;
          --amber: #FAB81F;
          --yellow: #FACC15;
          --cyan: #40D9FF;
          --cyan-click: #40BFEF;
          --red: #F04854;
          --text: #F2F4F7;
          --muted: #8E95A0;
          --dim: #61666F;
        }
        * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
        html, body {
          margin: 0;
          padding: 0;
          height: 100vh;
          height: 100dvh;
          overflow: hidden;
          background: var(--well);
          color: var(--text);
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", sans-serif;
          user-select: none;
          -webkit-user-select: none;
        }
        ::-webkit-scrollbar { width: 8px; height: 8px; }
        ::-webkit-scrollbar-track { background: #101215; border-radius: 999px; }
        ::-webkit-scrollbar-thumb { background: #2F333B; border-radius: 999px; border: 2px solid #101215; }
        ::-webkit-scrollbar-thumb:hover { background: #434852; }
        ::-webkit-scrollbar-thumb:active { background: #565C68; }
        ::-webkit-scrollbar-corner { background: transparent; }
        @supports not selector(::-webkit-scrollbar) {
          * { scrollbar-width: thin; scrollbar-color: #2F333B #101215; }
        }
        .hidden { display: none !important; }
        button { font-family: inherit; color: inherit; cursor: pointer; }
        button:focus-visible, select:focus-visible, input:focus-visible {
          outline: 1px solid var(--cyan-click);
          outline-offset: 1px;
        }

        /* Lock Screen */
        .auth-screen {
          position: fixed;
          inset: 0;
          background: #101215;
          display: flex;
          align-items: center;
          justify-content: center;
          padding: 20px;
          z-index: 900;
        }
        .auth-card {
          width: 100%;
          max-width: 340px;
          background: var(--chrome);
          border: 1px solid var(--rail-border);
          border-radius: 8px;
          padding: 22px 20px;
          box-shadow: 0 24px 60px rgba(0, 0, 0, 0.65);
        }
        .auth-brand {
          display: flex;
          align-items: center;
          justify-content: space-between;
          margin-bottom: 14px;
        }
        .auth-title {
          font-size: 15px;
          font-weight: 800;
          letter-spacing: 0.3px;
          color: var(--text);
        }
        .auth-sub {
          font-size: 12px;
          color: var(--muted);
          margin: 0 0 14px;
          line-height: 1.4;
        }
        .auth-input {
          width: 100%;
          padding: 10px 12px;
          border-radius: 4px;
          border: 1px solid var(--box-border);
          background: var(--box);
          color: var(--text);
          font-size: 14px;
          margin-bottom: 10px;
        }
        .auth-btn {
          width: 100%;
          padding: 10px 14px;
          border-radius: 4px;
          border: 1px solid rgba(64, 224, 115, 0.45);
          background: rgba(64, 224, 115, 0.14);
          color: var(--emerald);
          font-size: 13px;
          font-weight: 800;
          letter-spacing: 0.4px;
        }
        .auth-error {
          margin-top: 8px;
          min-height: 16px;
          font-size: 12px;
          color: var(--red);
        }

        /* Console Root */
        .console-root {
          display: flex;
          flex-direction: column;
          width: 100%;
          height: 100vh;
          height: 100dvh;
          background: var(--well);
          overflow: hidden;
        }

        /* Seamless Top Deck (#1C1E21 across Title Bar, Transport, Setlist) */
        .titlebar {
          height: 26px;
          min-height: 26px;
          background: var(--chrome);
          display: grid;
          grid-template-columns: 1fr auto 1fr;
          align-items: center;
          padding: 0 14px;
          gap: 8px;
          flex-shrink: 0;
        }
        .titlebar-left {
          font-size: 10px;
          font-weight: 700;
          color: #4E535B;
          letter-spacing: 0.3px;
          white-space: nowrap;
        }
        .titlebar-name {
          font-size: 12px;
          font-weight: 700;
          color: #FFFFFF;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
          max-width: 50vw;
          text-align: center;
        }
        .titlebar-right {
          display: flex;
          justify-content: flex-end;
          align-items: center;
          gap: 8px;
        }
        .conn-indicator {
          display: inline-flex;
          align-items: center;
          gap: 5px;
          font-size: 10px;
          font-weight: 600;
          color: #8C929C;
          white-space: nowrap;
        }
        .conn-dot {
          width: 6px;
          height: 6px;
          border-radius: 999px;
          background: #5D626B;
          flex-shrink: 0;
        }
        .conn-indicator.ok .conn-dot {
          background: var(--emerald);
        }
        .mob-view-select {
          display: none;
          height: 20px;
          padding: 0 5px;
          border-radius: 3px;
          border: 1px solid rgba(255, 255, 255, 0.12);
          background: var(--box);
          color: #C7CCD4;
          font-size: 10px;
          font-weight: 700;
        }

        /* Tier 1: Top Hardware Transport Bar */
        .transport-bar {
          background: var(--chrome);
          display: grid;
          grid-template-columns: minmax(260px, 1fr) auto minmax(200px, 1fr);
          align-items: center;
          gap: 12px;
          padding: 6px 14px 10px;
          flex-shrink: 0;
        }
        .transport-left {
          display: flex;
          align-items: center;
          gap: 8px;
          min-width: 0;
        }
        .meta-stack {
          display: flex;
          flex-direction: column;
          align-items: center;
          justify-content: center;
          min-width: 44px;
          height: 58px;
          gap: 3px;
        }
        .meta-bpm {
          font-size: 15px;
          font-weight: 800;
          color: #FFFFFF;
          font-variant-numeric: tabular-nums;
          line-height: 1.05;
          white-space: nowrap;
        }
        .meta-divider {
          width: 30px;
          height: 1px;
          background: rgba(255, 255, 255, 0.18);
        }
        .meta-ts {
          font-size: 12px;
          font-weight: 700;
          color: #A4AAB4;
          font-variant-numeric: tabular-nums;
          line-height: 1.05;
          white-space: nowrap;
        }
        .counter-box {
          background: var(--box);
          border: 1px solid var(--box-border);
          border-radius: 4px;
          padding: 0 16px;
          height: 58px;
          min-width: 118px;
          display: flex;
          flex-direction: column;
          align-items: center;
          justify-content: center;
          gap: 2px;
          cursor: pointer;
          box-shadow: inset 0 1px 3px rgba(0, 0, 0, 0.5);
        }
        .counter-box:hover { background: #181B1F; }
        .counter-time {
          font-size: 22px;
          font-weight: 500;
          font-family: ui-monospace, "SF Mono", Menlo, monospace;
          font-variant-numeric: tabular-nums;
          letter-spacing: 1px;
          line-height: 1.05;
          color: #FFFFFF;
        }
        .counter-sub {
          font-size: 10.5px;
          font-weight: 600;
          color: var(--muted);
          font-variant-numeric: tabular-nums;
          white-space: nowrap;
        }
        .pad-fire-btn {
          width: 58px;
          height: 58px;
          min-width: 58px;
          padding: 0;
          border-radius: 4px;
          border: 1px solid var(--box-border);
          background: var(--box);
          color: var(--emerald-rest);
          font-size: 12px;
          font-weight: 800;
          letter-spacing: 0.6px;
          box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.04);
          transition: border-color 120ms ease, color 120ms ease;
        }
        .pad-fire-btn.active {
          background: var(--box);
          border-color: var(--emerald);
          color: var(--emerald);
        }

        .transport-center {
          display: flex;
          align-items: center;
          justify-content: center;
          gap: 8px;
        }
        .hw-btn {
          width: 120px;
          height: 58px;
          border-radius: 4px;
          border: 1px solid rgba(0, 0, 0, 0.65);
          background: var(--box);
          display: inline-flex;
          align-items: center;
          justify-content: center;
          box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.04), 0 1px 2px rgba(0, 0, 0, 0.4);
          transition: background 120ms ease, border-color 120ms ease, transform 80ms ease;
        }
        .hw-btn.play-btn {
          width: 180px;
        }
        .hw-btn:hover { background: #191D21; }
        .hw-btn:active { transform: translateY(1px); }
        .hw-btn svg { width: 26px; height: 24px; display: block; }
        .hw-btn.play-active {
          border-color: rgba(64, 224, 115, 0.45);
          background: var(--box);
        }
        .hw-btn.stop-click {
          border-color: var(--cyan-click);
          background: rgba(64, 191, 239, 0.14);
        }
        .hw-btn.fade-out {
          border-color: rgba(0, 0, 0, 0.65);
          background: var(--box);
        }
        .hw-btn.fade-out svg { transform: scaleX(-1); }

        .transport-right {
          display: flex;
          align-items: center;
          justify-content: flex-end;
          gap: 8px;
        }
        .timeline-select {
          height: 44px;
          padding: 0 10px;
          border-radius: 4px;
          border: 1px solid rgba(0, 0, 0, 0.65);
          background: var(--box);
          color: #C7CCD4;
          font-size: 11px;
          font-weight: 700;
          box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.04);
          cursor: pointer;
        }
        .timeline-select:hover { background: #191D21; color: #FFFFFF; }

        /* Compact Mobile Header Controls */
        .mobile-transport-strip {
          display: none;
          background: var(--chrome);
          padding: 4px 8px 6px;
          flex-direction: column;
          gap: 6px;
          flex-shrink: 0;
        }
        .mobile-top-row {
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 6px;
        }
        .mobile-meta-group {
          display: flex;
          align-items: center;
          gap: 6px;
          min-width: 0;
        }
        .mobile-song-title {
          font-size: 12px;
          font-weight: 800;
          color: var(--text);
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
          max-width: 34vw;
          flex: 1 1 auto;
          text-align: right;
        }
        .mob-top-midi-btn {
          height: 24px;
          padding: 0 7px;
          border-radius: 4px;
          border: 1px solid var(--rail-border);
          background: var(--box);
          color: var(--muted);
          font-size: 9.5px;
          font-weight: 800;
          letter-spacing: 0.3px;
          white-space: nowrap;
          flex-shrink: 0;
        }
        .mob-top-midi-btn.active-red {
          border-color: var(--red);
          background: rgba(240, 72, 84, 0.16);
          color: var(--red);
        }
        .mobile-btn-row {
          display: grid;
          grid-template-columns: repeat(5, minmax(0, 1fr)) auto;
          gap: 5px;
          align-items: center;
        }
        .mob-hw-btn {
          height: 36px;
          border-radius: 4px;
          border: 1px solid var(--box-border);
          background: var(--box);
          color: var(--text);
          font-size: 11px;
          font-weight: 800;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          gap: 3px;
          padding: 0 6px;
        }
        .mob-hw-btn.pad-mob { color: var(--emerald-rest); }
        .mob-hw-btn svg { width: 17px; height: 16px; display: block; }
        .mob-hw-btn.active-white {
          border-color: transparent;
          background: #2E3136;
          color: #FFFFFF;
        }
        .mob-hw-btn.active-emerald {
          border-color: var(--emerald);
          background: var(--box);
          color: var(--emerald);
        }
        .mob-hw-btn.active-cyan {
          border-color: var(--cyan-click);
          background: rgba(64, 191, 239, 0.14);
          color: var(--cyan-click);
        }
        .mob-hw-btn.active-amber {
          border-color: var(--amber);
          background: rgba(250, 184, 31, 0.16);
          color: var(--amber);
        }
        .mob-hw-btn.fade-out svg { transform: scaleX(-1); }
        .mob-utility-row {
          display: flex;
          gap: 5px;
        }

        /* Tier 2: Horizontal Setlist Carousel (MainView parity) */
        .setlist-carousel {
          background: var(--chrome);
          border-bottom: 1px solid var(--wave-div);
          padding: 4px 26px 10px 16px;
          display: flex;
          gap: 12px;
          overflow-x: auto;
          overflow-y: hidden;
          flex-shrink: 0;
          touch-action: pan-x;
        }
        .song-card-wrap {
          position: relative;
          flex: 0 0 226px;
          width: 226px;
          overflow: visible;
        }
        .song-card {
          flex: 0 0 226px;
          width: 226px;
          display: flex;
          flex-direction: column;
          gap: 5px;
          cursor: pointer;
          background: transparent;
          border: none;
          padding: 0;
          text-align: left;
        }
        .transition-badge-btn {
          position: absolute;
          top: 0;
          right: -19px;
          z-index: 6;
          width: 26px;
          height: 26px;
          border-radius: 50%;
          padding: 0;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          background: #1F2126;
          border: 1px solid rgba(255, 255, 255, 0.35);
          color: rgba(255, 255, 255, 0.95);
          cursor: pointer;
          box-shadow: 0 1px 3px rgba(0, 0, 0, 0.45);
          transition: transform 100ms ease, filter 100ms ease;
        }
        .transition-badge-btn:hover { filter: brightness(1.15); }
        .transition-badge-btn:active { transform: scale(0.94); }
        .transition-badge-btn svg {
          width: 17px;
          height: 17px;
          display: block;
          flex-shrink: 0;
        }
        .transition-badge-btn.is-pad {
          background: #14331F;
          border: 1.8px solid #40E073;
          color: #40E073;
        }
        .transition-badge-btn.is-click {
          background: #142B3B;
          border: 1.8px solid #40BFEF;
          color: #40BFEF;
        }
        .transition-badge-btn.is-cue {
          background: #38290D;
          border: 1.8px solid #FAB81F;
          color: #FAB81F;
        }
        .transition-badge-btn.is-pad-click {
          background: linear-gradient(135deg, #14331F, #142B3B) padding-box, linear-gradient(135deg, #40E073, #40BFEF) border-box;
          border: 1.8px solid transparent;
          color: #40E073;
        }
        .transition-delay-pill {
          position: absolute;
          bottom: -9px;
          left: 50%;
          transform: translateX(-50%);
          font-size: 8.5px;
          font-weight: 900;
          font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
          padding: 1px 4px;
          border-radius: 4px;
          background: #1A1C21;
          border: 0.8px solid rgba(64, 224, 115, 0.7);
          color: #40E073;
          line-height: 1.1;
          white-space: nowrap;
          pointer-events: none;
        }
        .transition-delay-pill.is-click {
          color: #40BFEF;
          border-color: rgba(64, 191, 239, 0.7);
        }
        .song-card.placeholder {
          pointer-events: none;
          cursor: default;
        }
        .song-card-placeholder-box {
          width: 226px;
          height: 120px;
          border-radius: 4px;
          background: #222427;
        }
        .song-art {
          width: 226px;
          height: 120px;
          border-radius: 4px;
          position: relative;
          overflow: hidden;
          background: #23262B;
          border: 1px solid rgba(255, 255, 255, 0.06);
          display: flex;
          align-items: flex-end;
          padding: 8px;
        }
        .song-card.active .song-art {
          border: 1.4px solid rgba(255, 255, 255, 0.82);
        }
        .song-art img {
          position: absolute;
          inset: 0;
          width: 100%;
          height: 100%;
          object-fit: cover;
          display: block;
        }
        .song-art-scrim {
          position: absolute;
          inset: 0;
          background: rgba(0, 0, 0, 0.44);
          pointer-events: none;
          transition: background 140ms ease;
        }
        .song-card.active .song-art-scrim {
          background: rgba(0, 0, 0, 0);
        }
        .song-art-label {
          position: relative;
          z-index: 1;
          font-size: 12px;
          font-weight: 800;
          color: rgba(255, 255, 255, 0.88);
          text-shadow: 0 1px 4px rgba(0, 0, 0, 0.85);
          line-height: 1.15;
          display: -webkit-box;
          -webkit-line-clamp: 2;
          -webkit-box-orient: vertical;
          overflow: hidden;
        }
        .song-art.has-art .song-art-label {
          display: none;
        }
        .song-card-line {
          display: flex;
          align-items: center;
          gap: 4px;
          padding: 0 1px;
          min-width: 0;
          width: 226px;
          height: 24px;
        }
        .song-card-play {
          width: 10px;
          height: 12px;
          flex-shrink: 0;
          display: none;
        }
        .song-card.active .song-card-play {
          display: block;
        }
        .song-card-title {
          flex: 0 1 auto;
          min-width: 0;
          font-size: 15.5px;
          font-weight: 600;
          color: #8E95A0;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .song-card-key {
          flex-shrink: 0;
          font-size: 15.5px;
          font-weight: 600;
          color: #8E95A0;
          white-space: nowrap;
        }
        .song-card.active .song-card-title,
        .song-card.active .song-card-key {
          font-weight: 700;
          color: #FFFFFF;
        }

        /* Tier 3: Native PeanutButter Waveform Timeline Bay */
        .timeline-bay {
          background: var(--wave-bg);
          border-bottom: 1px solid var(--wave-div);
          position: relative;
          flex-shrink: 0;
          height: clamp(195px, 29vh, 260px);
          display: flex;
          flex-direction: column;
        }
        .timeline-bay.mode-progress {
          height: 60px;
          padding: 8px 14px;
          justify-content: center;
          gap: 6px;
        }
        .timeline-bay.mode-none {
          display: none;
        }
        #waveformCanvas {
          width: 100%;
          height: 100%;
          display: block;
          cursor: grab;
          touch-action: none;
        }
        #waveformCanvas:active { cursor: grabbing; }
        .progress-wrap {
          display: none;
          width: 100%;
          height: 100%;
          flex-direction: column;
          justify-content: center;
          gap: 5px;
        }
        .timeline-bay.mode-progress .progress-wrap { display: flex; }
        .timeline-bay.mode-progress #waveformCanvas { display: none; }
        .progress-bar-track {
          position: relative;
          height: 28px;
          border-radius: 6px;
          background: #12151B;
          border: 1px solid #2A2E35;
          overflow: hidden;
          cursor: pointer;
          touch-action: none;
        }
        .progress-bar-sections {
          position: absolute;
          inset: 0;
          pointer-events: none;
        }
        .progress-seg {
          position: absolute;
          top: 0;
          bottom: 0;
          display: flex;
          align-items: center;
          justify-content: center;
          padding: 0 3px;
          overflow: hidden;
          white-space: nowrap;
          font-size: 10px;
          font-weight: 800;
          letter-spacing: 0.2px;
          color: rgba(255, 255, 255, 0.88);
          border-left: 1px solid rgba(255, 255, 255, 0.16);
          box-sizing: border-box;
        }
        .progress-seg:first-child { border-left: none; }
        .progress-seg.active {
          color: #FFFFFF;
          box-shadow: inset 0 0 0 1px rgba(255, 255, 255, 0.45);
        }
        .progress-seg.queued { box-shadow: inset 0 0 0 1.5px #40D9FF; }
        .progress-seg.looped { box-shadow: inset 0 0 0 1.5px #FACC15; }
        .progress-bar-fill {
          position: absolute;
          left: 0;
          top: 0;
          bottom: 0;
          width: 0%;
          background: rgba(255, 255, 255, 0.13);
          pointer-events: none;
        }
        .progress-playhead {
          position: absolute;
          top: 0;
          bottom: 0;
          left: 0%;
          width: 2px;
          background: #FFFFFF;
          box-shadow: 0 0 4px rgba(0, 0, 0, 0.75);
          transform: translateX(-50%);
          pointer-events: none;
        }
        .progress-meta {
          display: flex;
          justify-content: space-between;
          font-size: 10.5px;
          font-weight: 700;
          color: var(--muted);
          font-variant-numeric: tabular-nums;
        }

        /* Tier 4: Bottom Console Bay */
        .console-lower {
          flex: 1 1 auto;
          min-height: 0;
          display: flex;
          flex-direction: row;
          background: var(--well);
          overflow: hidden;
        }
        .main-bay {
          flex: 1 1 auto;
          min-width: 0;
          min-height: 0;
          display: flex;
          flex-direction: column;
          overflow: hidden;
          background: var(--well);
        }
        .strips-scroller {
          flex: 1 1 auto;
          min-height: 0;
          display: flex;
          flex-direction: row;
          overflow-x: auto;
          overflow-y: hidden;
          touch-action: pan-x;
          background: var(--well);
          padding: 6px 8px;
          gap: 4px;
          scrollbar-width: none;
          -ms-overflow-style: none;
        }
        .strips-scroller::-webkit-scrollbar {
          display: none;
          width: 0;
          height: 0;
        }

        /* Right Dock (Action Rail + Master Strip) */
        .right-dock {
          display: flex;
          flex-direction: row;
          background: var(--dock);
          border-left: 1px solid #2C2E32;
          padding: 6px 0;
          flex-shrink: 0;
        }

        /* Channel & Bus Vertical Strip */
        .strip {
          flex: 0 0 80px;
          width: 80px;
          height: 100%;
          background: var(--strip);
          border-radius: 4px;
          border-right: 1px solid var(--strip-div);
          display: flex;
          flex-direction: column;
          align-items: center;
          padding: 8px 4px 6px;
          gap: 6px;
          touch-action: pan-x;
          position: relative;
        }
        .strip.master-strip {
          flex: 0 0 82px;
          width: 82px;
          background: var(--master-bg);
          border-radius: 4px;
          border-right: none;
          margin: 0 6px 0 2px;
          padding: 8px 4px 6px;
        }
        .solo-circle {
          width: 24px;
          height: 24px;
          min-height: 24px;
          border-radius: 999px;
          border: 1.5px solid #3C4047;
          background: #23262A;
          color: #9CA2AC;
          font-size: 11px;
          font-weight: 800;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          padding: 0;
          transition: background 100ms ease, border-color 100ms ease, color 100ms ease;
        }
        .solo-circle.solo-safe {
          border-color: var(--amber);
          color: var(--amber);
          background: rgba(250, 184, 31, 0.08);
        }
        .solo-circle.soloed {
          border-color: var(--amber);
          background: var(--amber);
          color: #0E0F11;
        }

        /* Authentic PeanutButter Pan Balance Bar */
        .pan-bar {
          width: 50px;
          height: 12px;
          min-height: 12px;
          border-radius: 3px;
          background: #141619;
          border: 1px solid #2A2D32;
          position: relative;
          cursor: ew-resize;
          touch-action: none;
        }
        .pan-center {
          position: absolute;
          left: 50%;
          top: 1px;
          bottom: 1px;
          width: 1px;
          background: rgba(255, 255, 255, 0.14);
          transform: translateX(-0.5px);
          pointer-events: none;
        }
        .pan-thumb {
          position: absolute;
          top: 1px;
          bottom: 1px;
          width: 4px;
          border-radius: 1.5px;
          background: #FFFFFF;
          border: none;
          transform: translateX(-50%);
          pointer-events: none;
        }
        .out-pill {
          height: 14px;
          min-height: 14px;
          max-width: 68px;
          padding: 0 5px;
          border-radius: 3px;
          background: #121417;
          border: 1px solid #2E3138;
          color: #9DA3AE;
          font-size: 9px;
          font-weight: 700;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }

        /* Centered Vertical Fader Well (60px) with Symmetrical VU Meters */
        .vfader-well {
          position: relative;
          width: 60px;
          flex: 1 1 auto;
          min-height: 100px;
          touch-action: pan-x;
        }
        .vfader-groove {
          position: absolute;
          left: 50%;
          top: 6px;
          bottom: 6px;
          width: 3px;
          transform: translateX(-50%);
          border-radius: 2px;
          background: #0F0F0F;
          border: 1px solid rgba(255, 255, 255, 0.05);
          pointer-events: none;
        }
        .vfader-vu-wrap {
          position: absolute;
          top: 6px;
          bottom: 6px;
          left: 50%;
          transform: translateX(-50%);
          width: 50px;
          display: flex;
          justify-content: space-between;
          align-items: stretch;
          pointer-events: none;
          z-index: 1;
        }
        .vu-col {
          position: relative;
          width: 3px;
          height: 100%;
          border-radius: 1px;
          background: linear-gradient(0deg, #2AD968 0%, #2AD968 62%, #F5C331 82%, #F04854 100%);
          overflow: hidden;
        }
        .vu-mask {
          position: absolute;
          left: 0;
          right: 0;
          top: 0;
          bottom: 0;
          background: #101215;
          transform-origin: top center;
          transform: scaleY(1);
          will-change: transform;
        }
        .vfader-ticks {
          position: absolute;
          inset: 0;
          pointer-events: none;
          z-index: 0;
        }
        .vfader-tick-pair {
          position: absolute;
          left: 0;
          right: 0;
          display: flex;
          justify-content: space-between;
          align-items: center;
          transform: translateY(50%);
        }
        .vfader-tick {
          width: 4px;
          height: 1px;
          background: #4D4D4D;
        }
        .vfader-tick-pair.unity .vfader-tick {
          width: 6px;
          height: 1.5px;
          background: #999999;
        }
        .vfader-cap {
          position: absolute;
          left: 50%;
          bottom: calc(var(--v, 0.8) * (100% - 32px));
          width: 42px;
          height: 32px;
          border-radius: 3px;
          transform: translateX(-50%);
          background: linear-gradient(180deg, #4F4F4F 0%, #323232 55%, #222222 100%);
          border: 1px solid #606060;
          box-shadow: 0 2px 6px rgba(0, 0, 0, 0.72), inset 0 1px 0 rgba(255, 255, 255, 0.20);
          pointer-events: auto;
          touch-action: none;
          cursor: ns-resize;
          z-index: 2;
          display: flex;
          align-items: center;
          justify-content: center;
        }
        .vfader-cap::after {
          content: "";
          position: absolute;
          inset: -6px -4px;
        }
        .vfader-cap-line {
          width: 34px;
          height: 2px;
          border-radius: 1px;
          background: #FFFFFF;
          opacity: 0.96;
          pointer-events: none;
        }
        .vfader-cap.click .vfader-cap-line {
          background: var(--cyan-click);
        }
        .strip.muted .vfader-cap-line,
        .strip.dimmed .vfader-cap-line {
          opacity: 0.35;
        }

        /* Strip Bottom Mute Label */
        .strip-name-btn {
          width: 100%;
          min-height: 26px;
          border: none;
          background: transparent;
          color: #E2E5EA;
          font-size: 10.5px;
          font-weight: 700;
          line-height: 1.1;
          text-align: center;
          padding: 2px 2px;
          border-radius: 3px;
          display: -webkit-box;
          -webkit-line-clamp: 2;
          -webkit-box-orient: vertical;
          overflow: hidden;
          word-break: break-word;
        }
        .strip-name-btn:hover { background: rgba(255, 255, 255, 0.05); }
        .strip.muted .strip-name-btn,
        .strip.dimmed .strip-name-btn {
          color: #61666F;
        }
        .master-label {
          font-size: 11px;
          font-weight: 800;
          color: var(--text);
          min-height: 26px;
          display: flex;
          align-items: center;
          justify-content: center;
        }

        /* Horizontal Cap-Only Fader (Mobile Pad) */
        .hfader-track {
          position: relative;
          width: 100%;
          height: 30px;
          touch-action: pan-y;
          display: flex;
          align-items: center;
        }
        .hfader-groove {
          position: relative;
          width: 100%;
          height: 4px;
          border-radius: 2px;
          background: #0F0F0F;
          border: 1px solid rgba(255, 255, 255, 0.08);
          pointer-events: none;
        }
        .hfader-cap {
          position: absolute;
          top: 50%;
          left: calc(var(--v, 0.8) * (100% - 18px));
          width: 18px;
          height: 26px;
          border-radius: 3px;
          transform: translateY(-50%);
          background: linear-gradient(90deg, #4F4F4F 0%, #323232 55%, #222222 100%);
          border: 1px solid #606060;
          box-shadow: 0 2px 5px rgba(0, 0, 0, 0.65), inset 0 1px 0 rgba(255, 255, 255, 0.20);
          pointer-events: auto;
          touch-action: none;
          cursor: ew-resize;
          display: flex;
          align-items: center;
          justify-content: center;
        }
        .hfader-cap::after {
          content: "";
          position: absolute;
          inset: -6px -6px;
        }
        .hfader-cap-line {
          width: 2px;
          height: 20px;
          border-radius: 1px;
          background: #FFFFFF;
          pointer-events: none;
        }

        /* Pad Player Bay (Desktop) */
        .pad-bay {
          flex: 1 1 auto;
          min-height: 0;
          display: flex;
          flex-direction: row;
          overflow: hidden;
          background: #17191C;
        }
        .pad-center {
          flex: 1 1 auto;
          min-width: 0;
          background: #17191C;
          display: flex;
          flex-direction: column;
          align-items: center;
          justify-content: center;
          padding: 16px 20px;
          gap: 12px;
          overflow-y: auto;
        }
        .pad-toolbar {
          width: 100%;
          max-width: 680px;
          display: flex;
          align-items: center;
          gap: 8px;
        }
        .pad-pack-select {
          flex: 1 1 auto;
          height: 32px;
          border-radius: 4px;
          border: 1px solid var(--rail-border);
          background: var(--box);
          color: var(--text);
          font-size: 12px;
          font-weight: 700;
          padding: 0 8px;
        }
        .pad-link-btn {
          height: 32px;
          padding: 0 14px;
          border-radius: 4px;
          border: 1px solid var(--rail-border);
          background: var(--rail-btn);
          color: var(--muted);
          font-size: 11px;
          font-weight: 800;
          letter-spacing: 0.4px;
        }
        .pad-link-btn.active {
          border-color: rgba(64, 224, 115, 0.45);
          background: var(--box);
          color: var(--emerald);
        }
        .pad-grid {
          width: 100%;
          max-width: 680px;
          display: grid;
          grid-template-columns: repeat(6, minmax(0, 1fr));
          gap: 8px;
        }
        .pad-key {
          height: 62px;
          border-radius: 6px;
          border: 1px solid var(--rail-border);
          background: #14171A;
          color: #D2D6DC;
          font-size: 15px;
          font-weight: 800;
          transition: border-color 100ms ease, background 100ms ease, color 100ms ease;
        }
        .pad-key:hover:not(:disabled) { background: #1B1F23; }
        .pad-key.active {
          border-color: var(--emerald);
          background: rgba(64, 224, 115, 0.18);
          color: var(--emerald);
        }
        .pad-key:disabled {
          opacity: 0.35;
          cursor: not-allowed;
        }

        /* Right Action Rail (Top-Aligned, Borderless Matte #262626 Squares) */
        .action-rail {
          width: 66px;
          min-width: 66px;
          background: var(--dock);
          padding: 2px 6px 0;
          display: flex;
          flex-direction: column;
          justify-content: flex-start;
          align-items: center;
          gap: 8px;
          overflow-y: auto;
        }
        .rail-btn {
          width: 54px;
          height: 42px;
          min-height: 42px;
          border-radius: 4px;
          border: 1px solid transparent;
          background: var(--rail-btn);
          color: #8C8C8C;
          font-size: 9px;
          font-weight: 800;
          letter-spacing: 0.25px;
          line-height: 1.1;
          padding: 3px 2px;
          display: flex;
          flex-direction: column;
          align-items: center;
          justify-content: center;
          gap: 2px;
          text-align: center;
          transition: background 100ms ease, color 100ms ease;
        }
        .rail-btn.rail-single { font-size: 10px; }
        .rail-btn:hover { background: var(--rail-btn-hover); }
        .rail-btn svg { width: 16px; height: 16px; display: block; }
        .rail-btn.loop-btn {
          flex-direction: row;
          gap: 3px;
          font-size: 11px;
        }
        .rail-btn.loop-btn svg { width: 13px; height: 13px; }
        .rail-btn.active {
          color: #FFFFFF;
        }
        .rail-btn.active-amber {
          border-color: var(--amber);
          background: rgba(250, 184, 31, 0.18);
          color: var(--amber);
        }
        .rail-btn.active-red {
          border-color: var(--red);
          background: rgba(240, 72, 84, 0.20);
          color: var(--red);
        }

        /* Mobile Views */
        .mobile-panel {
          display: none;
          flex: 1 1 auto;
          min-height: 0;
          overflow-y: auto;
          padding: 10px;
          background: var(--well);
        }
        .mobile-sections-grid {
          display: grid;
          grid-template-columns: repeat(2, minmax(0, 1fr));
          gap: 8px;
        }
        .mob-sec-btn {
          min-height: 56px;
          border-radius: 5px;
          border: 1px solid var(--rail-border);
          background: var(--strip);
          color: var(--text);
          padding: 8px 10px;
          display: flex;
          align-items: center;
          justify-content: flex-start;
          gap: 8px;
          text-align: left;
          font-size: 13px;
          font-weight: 700;
        }
        .mob-sec-swatch {
          width: 4px;
          height: 30px;
          border-radius: 2px;
          flex-shrink: 0;
        }
        .mob-sec-btn.active {
          border-color: rgba(255, 255, 255, 0.65);
          background: #282B31;
        }
        .mob-sec-btn.queued {
          border-color: var(--cyan);
          box-shadow: inset 0 0 0 1px rgba(64, 217, 255, 0.45);
        }
        .mob-setlist-list {
          display: flex;
          flex-direction: column;
          gap: 6px;
        }
        .mob-song-row-wrap {
          display: flex;
          align-items: center;
          gap: 8px;
          min-width: 0;
        }
        .mob-song-row {
          flex: 1 1 auto;
          min-width: 0;
          display: flex;
          align-items: center;
          gap: 10px;
          padding: 6px;
          border-radius: 5px;
          border: 1px solid var(--rail-border);
          background: var(--strip);
          text-align: left;
        }
        .mob-transition-badge-btn {
          position: relative;
          flex: 0 0 28px;
          width: 28px;
          height: 28px;
          border-radius: 50%;
          padding: 0;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          background: #1F2126;
          border: 1px solid rgba(255, 255, 255, 0.35);
          color: rgba(255, 255, 255, 0.95);
          cursor: pointer;
        }
        .mob-transition-badge-btn svg {
          width: 18px;
          height: 18px;
          display: block;
        }
        .mob-transition-badge-btn.is-pad { background: #14331F; border: 1.8px solid #40E073; color: #40E073; }
        .mob-transition-badge-btn.is-click { background: #142B3B; border: 1.8px solid #40BFEF; color: #40BFEF; }
        .mob-transition-badge-btn.is-cue { background: #38290D; border: 1.8px solid #FAB81F; color: #FAB81F; }
        .mob-transition-badge-btn.is-pad-click {
          background: linear-gradient(135deg, #14331F, #142B3B) padding-box, linear-gradient(135deg, #40E073, #40BFEF) border-box;
          border: 1.8px solid transparent;
          color: #40E073;
        }

        /* Transitions Popover Menu */
        .popover-backdrop {
          position: fixed;
          inset: 0;
          z-index: 400;
          background: transparent;
        }
        .transition-popover {
          position: fixed;
          z-index: 410;
          width: 268px;
          max-width: calc(100vw - 16px);
          max-height: calc(100vh - 16px);
          overflow-y: auto;
          padding: 8px;
          background: #1F2126;
          border: 1px solid rgba(255, 255, 255, 0.14);
          border-radius: 8px;
          box-shadow: 0 12px 32px rgba(0, 0, 0, 0.65);
          display: flex;
          flex-direction: column;
          gap: 3px;
          color: #FFFFFF;
        }
        .tp-row {
          width: 100%;
          display: flex;
          align-items: center;
          gap: 10px;
          padding: 6px 8px;
          border: none;
          border-radius: 4px;
          background: transparent;
          color: #FFFFFF;
          font-size: 12.5px;
          font-weight: 500;
          text-align: left;
          cursor: pointer;
        }
        .tp-row:hover { background: rgba(255, 255, 255, 0.08); }
        .tp-row-static {
          width: 100%;
          display: flex;
          align-items: center;
          gap: 10px;
          padding: 4px 8px;
          font-size: 12.5px;
          font-weight: 500;
          color: #FFFFFF;
        }
        .tp-row-static.disabled {
          opacity: 0.45;
          color: rgba(255, 255, 255, 0.55);
        }
        .tp-icon {
          width: 18px;
          height: 16px;
          flex-shrink: 0;
          display: inline-flex;
          align-items: center;
          justify-content: center;
          color: rgba(255, 255, 255, 0.88);
        }
        .tp-icon svg { width: 16px; height: 16px; display: block; }
        .tp-icon.green { color: #40E073; }
        .tp-icon.cyan { color: #40BFEF; }
        .tp-icon.amber { color: #FAB81F; }
        .tp-icon.muted { color: rgba(255, 255, 255, 0.35); }
        .tp-label { flex: 1 1 auto; min-width: 0; }
        .tp-check {
          width: 14px;
          height: 14px;
          color: #4794FA;
          flex-shrink: 0;
        }
        .tp-divider {
          height: 1px;
          background: rgba(255, 255, 255, 0.12);
          margin: 4px 0;
        }
        .tp-switch {
          position: relative;
          width: 34px;
          height: 20px;
          border-radius: 999px;
          border: none;
          padding: 2px;
          background: #3A3D45;
          cursor: pointer;
          flex-shrink: 0;
          transition: background 140ms ease;
        }
        .tp-switch[aria-checked="true"] { background: #3478F6; }
        .tp-switch:disabled { cursor: not-allowed; opacity: 0.55; }
        .tp-switch-thumb {
          display: block;
          width: 16px;
          height: 16px;
          border-radius: 50%;
          background: #FFFFFF;
          box-shadow: 0 1px 2px rgba(0, 0, 0, 0.4);
          transform: translateX(0);
          transition: transform 140ms ease;
        }
        .tp-switch[aria-checked="true"] .tp-switch-thumb { transform: translateX(14px); }
        .tp-panel {
          margin: 2px 6px 2px 26px;
          padding: 7px;
          border-radius: 6px;
          background: rgba(255, 255, 255, 0.05);
          display: flex;
          flex-direction: column;
          gap: 5px;
        }
        .tp-panel-title {
          font-size: 10.5px;
          font-weight: 600;
          color: rgba(255, 255, 255, 0.72);
        }
        .tp-pill-row {
          display: flex;
          gap: 4px;
        }
        .tp-pill {
          flex: 1 1 0;
          min-width: 0;
          padding: 4px 5px;
          border-radius: 4px;
          border: none;
          background: rgba(255, 255, 255, 0.14);
          color: rgba(255, 255, 255, 0.85);
          font-size: 10px;
          font-weight: 600;
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
          cursor: pointer;
        }
        .tp-pill.selected-green { background: #40E073; color: #000000; font-weight: 700; }
        .tp-pill.selected-cyan { background: #40BFEF; color: #000000; font-weight: 700; }
        .tp-delay-row {
          margin: 2px 6px 2px 26px;
          padding: 6px 8px;
          border-radius: 6px;
          background: rgba(255, 255, 255, 0.05);
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 6px;
        }
        .tp-delay-label {
          font-size: 10.5px;
          font-weight: 600;
          color: rgba(255, 255, 255, 0.75);
          white-space: nowrap;
        }
        .tp-delay-controls {
          display: flex;
          align-items: center;
          gap: 4px;
        }
        .tp-step-btn {
          width: 22px;
          height: 22px;
          border-radius: 4px;
          border: none;
          background: #33363E;
          color: #FFFFFF;
          font-size: 12px;
          font-weight: 700;
          font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
          cursor: pointer;
          padding: 0;
        }
        .tp-step-btn:hover { background: #41454F; }
        .tp-delay-input-wrap {
          display: flex;
          align-items: center;
          gap: 3px;
          height: 22px;
          padding: 0 5px;
          border-radius: 4px;
          background: #17191D;
          border: 1px solid rgba(255, 255, 255, 0.14);
        }
        .tp-delay-input {
          width: 30px;
          border: none;
          outline: none;
          background: transparent;
          color: #FFFFFF;
          font-size: 11px;
          font-weight: 700;
          font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
          text-align: right;
          padding: 0;
        }
        .tp-delay-unit {
          font-size: 10px;
          font-weight: 600;
          color: rgba(255, 255, 255, 0.58);
          white-space: nowrap;
        }

        /* Lane Marker Hover Tooltip */
        .midi-cue-tooltip {
          position: fixed;
          z-index: 420;
          pointer-events: none;
          padding: 6px 10px;
          border-radius: 7px;
          background: #1C1E22;
          border: 1px solid rgba(255, 255, 255, 0.16);
          box-shadow: 0 8px 22px rgba(0, 0, 0, 0.58);
          font-size: 11.5px;
          font-weight: 600;
          color: #F2F4F7;
          white-space: nowrap;
          display: flex;
          align-items: center;
          gap: 8px;
          max-width: min(320px, calc(100vw - 16px));
        }
        .lane-tip-shape {
          width: 10px;
          height: 10px;
          flex-shrink: 0;
          display: block;
        }
        .lane-tip-text {
          display: flex;
          flex-direction: column;
          gap: 1px;
          min-width: 0;
        }
        .lane-tip-title {
          font-size: 11.5px;
          font-weight: 700;
          color: #F2F4F7;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .lane-tip-sub {
          font-size: 10.5px;
          font-weight: 500;
          color: #A0A7B4;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .lane-tip-desc {
          font-size: 10.5px;
          font-weight: 400;
          color: #C5CAD3;
          white-space: normal;
          line-height: 1.3;
          margin-top: 2px;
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
          color: var(--red);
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
          background: var(--red);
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
        .mob-song-row.active {
          border-color: rgba(255, 255, 255, 0.45);
          background: #23262C;
        }
        .mob-song-thumb {
          width: 64px;
          height: 36px;
          border-radius: 4px;
          overflow: hidden;
          flex-shrink: 0;
          position: relative;
          background: #23262B;
        }
        .mob-song-thumb img {
          width: 100%;
          height: 100%;
          object-fit: cover;
          display: block;
        }
        .mob-song-info {
          flex: 1 1 auto;
          min-width: 0;
          display: flex;
          flex-direction: column;
          gap: 2px;
        }
        .mob-song-name {
          font-size: 13px;
          font-weight: 700;
          color: var(--text);
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .mob-song-sub {
          font-size: 11px;
          color: var(--muted);
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .mob-pad-card {
          background: var(--strip);
          border: 1px solid var(--rail-border);
          border-radius: 6px;
          padding: 10px;
          display: flex;
          flex-direction: column;
          gap: 10px;
        }
        .mob-pad-controls {
          display: flex;
          align-items: center;
          gap: 8px;
        }
        .mob-pad-ms-btn {
          height: 30px;
          min-width: 34px;
          border-radius: 4px;
          border: 1px solid var(--rail-border);
          background: var(--box);
          color: var(--muted);
          font-size: 11.5px;
          font-weight: 800;
        }
        .mob-pad-ms-btn.muted { border-color: var(--red); background: rgba(240, 72, 84, 0.16); color: var(--red); }
        .mob-pad-ms-btn.soloed { border-color: var(--amber); background: var(--amber); color: #0E0F11; }

        /* Mobile Bottom Tab Bar */
        .mobile-tab-bar {
          display: none;
          background: var(--chrome);
          border-top: 1px solid #0B0D0F;
          padding: 4px 6px calc(6px + env(safe-area-inset-bottom));
          grid-template-columns: repeat(5, minmax(0, 1fr));
          gap: 4px;
          flex-shrink: 0;
        }
        .mob-tab-btn {
          height: 40px;
          border-radius: 4px;
          border: 1px solid transparent;
          background: transparent;
          color: var(--muted);
          font-size: 10px;
          font-weight: 800;
          letter-spacing: 0.2px;
        }
        .mob-tab-btn.active {
          background: #23262C;
          border-color: var(--rail-border);
          color: var(--emerald);
        }

        /* Responsive Breakpoint (< 900px) */
        @media (max-width: 899px) {
          .transport-bar { display: none; }
          .setlist-carousel { display: none; }
          .action-rail { display: none; }
          .right-dock { border-left: 1px solid #222427; padding: 0; background: var(--well); }
          .strip.master-strip { margin: 6px 6px 6px 0; height: auto; border-left: 1px solid #26282B; }
          .mob-view-select { display: inline-block; }
          .mobile-transport-strip { display: flex; }
          .mobile-tab-bar { display: grid; }
          .timeline-bay { height: 108px; }
          .timeline-bay.mode-progress { height: 42px; }
          .strip { flex: 0 0 70px; width: 70px; }
          .strip.master-strip { flex: 0 0 72px; width: 72px; }
          .pan-bar { width: 48px; }
          .pad-key { height: 46px; font-size: 13px; border-radius: 4px; }
          .console-root[data-mobile-tab="sections"] .console-lower .main-bay,
          .console-root[data-mobile-tab="pad"] .console-lower .main-bay,
          .console-root[data-mobile-tab="setlist"] .console-lower .main-bay {
            display: none;
          }
          .console-root[data-mobile-tab="sections"] #mobileSectionsPanel,
          .console-root[data-mobile-tab="pad"] #mobilePadPanel,
          .console-root[data-mobile-tab="setlist"] #mobileSetlistPanel {
            display: block;
          }
        }
      </style>
    </head>
    <body>
      <div id="authCard" class="auth-screen hidden">
        <div class="auth-card">
          <div class="auth-brand">
            <span class="auth-title">PeanutButter Remote</span>
            <span class="conn-indicator" id="authStatusBadge"><span class="conn-dot"></span><span>Locked</span></span>
          </div>
          <p class="auth-sub">Enter the remote password configured in PeanutButter Settings to access this stage console.</p>
          <form id="authForm">
            <input id="authPassword" class="auth-input" type="password" placeholder="Remote password" autocomplete="current-password" />
            <button type="submit" class="auth-btn">Unlock Console</button>
          </form>
          <div id="authError" class="auth-error"></div>
        </div>
      </div>

      <div id="consoleRoot" class="console-root" data-mobile-tab="mixer">
        <!-- Title Bar -->
        <div class="titlebar">
          <div class="titlebar-left">PeanutButter Remote</div>
          <div id="setlistTitleText" class="titlebar-name">New Setlist</div>
          <div class="titlebar-right">
            <select id="mobViewModeSelect" class="mob-view-select" aria-label="Remote Layout">
              <option value="console" selected>Console</option>
              <option value="classic">Classic</option>
              <option value="simple">Simple</option>
            </select>
            <span id="connBadge" class="conn-indicator">
              <span class="conn-dot"></span>
              <span id="connText">Connecting</span>
            </span>
          </div>
        </div>

        <!-- Tier 1: Desktop / iPad Hardware Transport Bar -->
        <div class="transport-bar">
          <div class="transport-left">
            <div class="meta-stack">
              <div id="bpmReadout" class="meta-bpm">--</div>
              <div class="meta-divider"></div>
              <div id="tsReadout" class="meta-ts">4/4</div>
            </div>
            <div id="counterBox" class="counter-box" title="Click to toggle Elapsed/Total vs. Bar/Beat">
              <div id="timeReadout" class="counter-time">00:00</div>
              <div id="barBeatReadout" class="counter-sub">0:00 / 0:00</div>
            </div>
            <button id="padFireBtn" type="button" class="pad-fire-btn">PAD</button>
          </div>

          <div class="transport-center">
            <button id="rtzBtn" type="button" class="hw-btn" aria-label="Return to Zero"></button>
            <button id="playBtn" type="button" class="hw-btn play-btn" aria-label="Play or Pause"></button>
            <button id="fadeBtn" type="button" class="hw-btn" aria-label="Fade Out or In"></button>
          </div>

          <div class="transport-right">
            <select id="viewModeSelect" class="timeline-select" aria-label="Remote Layout" title="Switch layout">
              <option value="console" selected>Console</option>
              <option value="classic">Classic</option>
              <option value="simple">Simple</option>
            </select>
            <select id="timelineModeSelect" class="timeline-select" aria-label="Timeline Display Mode">
              <option value="waveform">Waveform</option>
              <option value="waveform-full">Full Song</option>
              <option value="progress">Progress Bar</option>
              <option value="none">None</option>
            </select>
          </div>
        </div>

        <!-- Compact Mobile Transport Header -->
        <div class="mobile-transport-strip">
          <div class="mobile-top-row">
            <div class="mobile-meta-group">
              <span id="mobTimeReadout" class="counter-time" style="font-size:15px;letter-spacing:0.4px;">00:00</span>
              <span id="mobBarBeatReadout" class="counter-sub">Bar 1.1</span>
              <span id="mobMetaReadout" class="counter-sub">--</span>
            </div>
            <span id="mobSongTitle" class="mobile-song-title">No Song</span>
            <button id="mobMuteMidiBtn" type="button" class="mob-top-midi-btn">MUTE MIDI</button>
          </div>
          <div class="mobile-btn-row">
            <button id="mobRtzBtn" type="button" class="mob-hw-btn" aria-label="Return to Zero"></button>
            <button id="mobPlayBtn" type="button" class="mob-hw-btn" aria-label="Play or Pause"></button>
            <button id="mobFadeBtn" type="button" class="mob-hw-btn" aria-label="Fade"></button>
            <button id="mobLoop1xBtn" type="button" class="mob-hw-btn"></button>
            <button id="mobLoopInfBtn" type="button" class="mob-hw-btn"></button>
            <button id="mobPadFireBtn" type="button" class="mob-hw-btn pad-mob">PAD</button>
          </div>
          <div id="mobUtilityRow" class="mob-utility-row hidden">
            <button id="mobClearSolosBtn" type="button" class="mob-hw-btn active-amber" style="flex:1;height:28px;font-size:10px;">CLEAR SOLOS</button>
          </div>
        </div>

        <!-- Tier 2: Horizontal Setlist Carousel -->
        <div id="setlistCarousel" class="setlist-carousel" role="list" aria-label="Setlist"></div>

        <!-- Tier 3: Native PeanutButter Waveform Timeline Bay -->
        <div id="timelineBay" class="timeline-bay">
          <canvas id="waveformCanvas"></canvas>
          <div class="progress-wrap">
            <div id="progressBarTrack" class="progress-bar-track">
              <div id="progressBarSections" class="progress-bar-sections"></div>
              <div id="progressBarFill" class="progress-bar-fill"></div>
              <div id="progressPlayhead" class="progress-playhead"></div>
            </div>
            <div class="progress-meta">
              <span id="progressTimeLabel">00:00</span>
              <span id="progressSectionLabel"></span>
              <span id="progressDurationLabel">00:00</span>
            </div>
          </div>
        </div>

        <!-- Tier 4: Bottom Mixer / Pad Bay + Right Dock (Action Rail + Master) -->
        <div class="console-lower">
          <div class="main-bay">
            <div id="tracksScroller" class="strips-scroller"></div>
            <div id="busesScroller" class="strips-scroller hidden"></div>
            <div id="padBay" class="pad-bay hidden">
              <div id="padStripHost" class="strip" style="margin:6px 0 6px 8px;"></div>
              <div class="pad-center">
                <div class="pad-toolbar">
                  <select id="padPackSelect" class="pad-pack-select" aria-label="Pad Pack"></select>
                  <button id="padLinkBtn" type="button" class="pad-link-btn">LINK</button>
                </div>
                <div id="padKeyGrid" class="pad-grid"></div>
              </div>
            </div>
          </div>

          <div id="mobileSectionsPanel" class="mobile-panel">
            <div id="mobileSectionsGrid" class="mobile-sections-grid"></div>
          </div>

          <div id="mobilePadPanel" class="mobile-panel">
            <div class="mob-pad-card">
              <div class="pad-toolbar" style="max-width:none;">
                <select id="mobPadPackSelect" class="pad-pack-select" aria-label="Pad Pack"></select>
                <button id="mobPadLinkBtn" type="button" class="pad-link-btn">LINK</button>
              </div>
              <div id="mobPadKeyGrid" class="pad-grid" style="max-width:none;"></div>
              <div class="mob-pad-controls">
                <span style="font-size:11px;font-weight:800;color:var(--muted);min-width:28px;">VOL</span>
                <div id="mobPadVolSlot" style="flex:1;"></div>
                <button id="mobPadMuteBtn" type="button" class="mob-pad-ms-btn">M</button>
                <button id="mobPadSoloBtn" type="button" class="mob-pad-ms-btn">S</button>
              </div>
            </div>
          </div>

          <div id="mobileSetlistPanel" class="mobile-panel">
            <div id="mobileSetlistList" class="mob-setlist-list"></div>
          </div>

          <div class="right-dock">
            <!-- Right Action Rail (Top-Aligned, Borderless Matte Squares) -->
            <div class="action-rail">
              <button id="clearSolosBtn" type="button" class="rail-btn active-amber hidden">CLEAR<br/>SOLOS</button>
              <button id="tracksModeBtn" type="button" class="rail-btn active" aria-label="Tracks"></button>
              <button id="busesBtn" type="button" class="rail-btn rail-single">BUSES</button>
              <button id="padPlayerBtn" type="button" class="rail-btn">PAD<br/>PLAYER</button>
              <button id="muteMidiBtn" type="button" class="rail-btn">MUTE<br/>MIDI</button>
              <button id="loop1xBtn" type="button" class="rail-btn loop-btn" aria-label="Single Loop"></button>
              <button id="loopInfBtn" type="button" class="rail-btn loop-btn" aria-label="Infinite Loop"></button>
            </div>

            <!-- Right-Pinned Master Strip -->
            <div id="masterStripHost" class="strip master-strip"></div>
          </div>
        </div>

        <!-- Mobile Bottom Tab Bar -->
        <div id="mobileTabBar" class="mobile-tab-bar">
          <button type="button" class="mob-tab-btn active" data-tab="mixer">Mixer</button>
          <button type="button" class="mob-tab-btn" data-tab="buses">Buses</button>
          <button type="button" class="mob-tab-btn" data-tab="sections">Sections</button>
          <button type="button" class="mob-tab-btn" data-tab="pad">Pad</button>
          <button type="button" class="mob-tab-btn" data-tab="setlist">Setlist</button>
        </div>
      </div>

      <div id="transitionPopoverBackdrop" class="popover-backdrop hidden"></div>
      <div id="transitionPopover" class="transition-popover hidden" role="dialog" aria-label="Song Transition"></div>
      <div id="midiCueTooltip" class="midi-cue-tooltip hidden" role="tooltip"></div>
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
      (() => {
        // View mode persistence / redirect to Classic if preferred
        try {
          if (location.search.includes("view=console")) {
            localStorage.setItem("pb_remote_view_mode", "console");
          } else {
            const pref = localStorage.getItem("pb_remote_view_mode");
            if (pref === "classic") {
              location.replace("/?view=classic");
              return;
            } else if (pref === "simple") {
              location.replace("/?view=simple");
              return;
            }
          }
        } catch (_) {}

        const SVG_NS = "http://www.w3.org/2000/svg";
        const PAD_KEYS_TOP = ["Db", "Eb", "Gb", "Ab", "Bb", "B"];
        const PAD_KEYS_BOT = ["C", "D", "E", "F", "G", "A"];
        const FALLBACK_GRADIENTS = [
          "linear-gradient(135deg, #27323F 0%, #161A20 100%)",
          "linear-gradient(135deg, #2E2B3B 0%, #181720 100%)",
          "linear-gradient(135deg, #263532 0%, #151C1B 100%)",
          "linear-gradient(135deg, #392E28 0%, #1C1715 100%)",
          "linear-gradient(135deg, #2B3440 0%, #171A21 100%)",
          "linear-gradient(135deg, #362C37 0%, #1A161C 100%)"
        ];
        const TICK_PERCENTS = [0, 20, 40, 56, 80, 100];
        const DEADZONE_PX = 3.5;
        const DBLTAP_MS = 300;
        const SHARP_TO_FLAT = { "C#": "Db", "D#": "Eb", "F#": "Gb", "G#": "Ab", "A#": "Bb" };

        function normKey(k) {
          if (!k) return "";
          const trimmed = String(k).trim();
          const base = (trimmed.length > 1 && trimmed.endsWith("m")) ? trimmed.slice(0, -1) : trimmed;
          return SHARP_TO_FLAT[base] || base;
        }

        function abbreviateSection(name) {
          const s = String(name || "").trim();
          if (!s) return "?";
          const lower = s.toLowerCase();
          let suffix = "";
          for (let i = s.length - 1; i >= 0; i--) {
            const ch = s.charAt(i);
            if (ch >= "0" && ch <= "9") suffix = ch + suffix;
            else break;
          }
          if (lower.startsWith("count")) return "Co";
          if (lower.startsWith("pre")) return "Pc" + suffix;
          if (lower.startsWith("intro")) return "I" + suffix;
          if (lower.startsWith("verse")) return "V" + suffix;
          if (lower.startsWith("chorus")) return "C" + suffix;
          if (lower.startsWith("bridge")) return "B" + suffix;
          if (lower.startsWith("turn")) return "T" + suffix;
          if (lower.startsWith("refrain")) return "R" + suffix;
          if (lower.startsWith("interlude")) return "In" + suffix;
          if (lower.startsWith("instrumental")) return "Is" + suffix;
          if (lower.startsWith("outro")) return "O" + suffix;
          if (lower.startsWith("end")) return "E" + suffix;
          if (lower.startsWith("tag")) return "Tg" + suffix;
          if (lower.startsWith("vamp")) return "Vp" + suffix;
          return s.slice(0, 2);
        }

        function hexToRgba(hex, alpha) {
          let h = String(hex || "#40BFEF").replace("#", "").trim();
          if (h.length === 3) h = h[0] + h[0] + h[1] + h[1] + h[2] + h[2];
          if (h.length !== 6) return "rgba(64,191,239," + alpha + ")";
          const r = parseInt(h.slice(0, 2), 16);
          const g = parseInt(h.slice(2, 4), 16);
          const b = parseInt(h.slice(4, 6), 16);
          if (Number.isNaN(r) || Number.isNaN(g) || Number.isNaN(b)) {
            return "rgba(64,191,239," + alpha + ")";
          }
          return "rgba(" + r + "," + g + "," + b + "," + alpha + ")";
        }

        const els = {
          authCard: document.getElementById("authCard"),
          authForm: document.getElementById("authForm"),
          authPassword: document.getElementById("authPassword"),
          authError: document.getElementById("authError"),
          setlistTitleText: document.getElementById("setlistTitleText"),
          connBadge: document.getElementById("connBadge"),
          connText: document.getElementById("connText"),
          viewModeSelect: document.getElementById("viewModeSelect"),
          mobViewModeSelect: document.getElementById("mobViewModeSelect"),
          bpmReadout: document.getElementById("bpmReadout"),
          tsReadout: document.getElementById("tsReadout"),
          counterBox: document.getElementById("counterBox"),
          timeReadout: document.getElementById("timeReadout"),
          barBeatReadout: document.getElementById("barBeatReadout"),
          padFireBtn: document.getElementById("padFireBtn"),
          rtzBtn: document.getElementById("rtzBtn"),
          playBtn: document.getElementById("playBtn"),
          fadeBtn: document.getElementById("fadeBtn"),
          timelineModeSelect: document.getElementById("timelineModeSelect"),
          mobTimeReadout: document.getElementById("mobTimeReadout"),
          mobBarBeatReadout: document.getElementById("mobBarBeatReadout"),
          mobMetaReadout: document.getElementById("mobMetaReadout"),
          mobSongTitle: document.getElementById("mobSongTitle"),
          mobMuteMidiBtn: document.getElementById("mobMuteMidiBtn"),
          mobRtzBtn: document.getElementById("mobRtzBtn"),
          mobPlayBtn: document.getElementById("mobPlayBtn"),
          mobFadeBtn: document.getElementById("mobFadeBtn"),
          mobLoop1xBtn: document.getElementById("mobLoop1xBtn"),
          mobLoopInfBtn: document.getElementById("mobLoopInfBtn"),
          mobPadFireBtn: document.getElementById("mobPadFireBtn"),
          mobUtilityRow: document.getElementById("mobUtilityRow"),
          mobClearSolosBtn: document.getElementById("mobClearSolosBtn"),
          setlistCarousel: document.getElementById("setlistCarousel"),
          timelineBay: document.getElementById("timelineBay"),
          waveformCanvas: document.getElementById("waveformCanvas"),
          progressBarTrack: document.getElementById("progressBarTrack"),
          progressBarSections: document.getElementById("progressBarSections"),
          progressBarFill: document.getElementById("progressBarFill"),
          progressPlayhead: document.getElementById("progressPlayhead"),
          progressTimeLabel: document.getElementById("progressTimeLabel"),
          progressSectionLabel: document.getElementById("progressSectionLabel"),
          progressDurationLabel: document.getElementById("progressDurationLabel"),
          tracksScroller: document.getElementById("tracksScroller"),
          busesScroller: document.getElementById("busesScroller"),
          padBay: document.getElementById("padBay"),
          padStripHost: document.getElementById("padStripHost"),
          padPackSelect: document.getElementById("padPackSelect"),
          padLinkBtn: document.getElementById("padLinkBtn"),
          padKeyGrid: document.getElementById("padKeyGrid"),
          mobPadPackSelect: document.getElementById("mobPadPackSelect"),
          mobPadLinkBtn: document.getElementById("mobPadLinkBtn"),
          mobPadKeyGrid: document.getElementById("mobPadKeyGrid"),
          mobPadVolSlot: document.getElementById("mobPadVolSlot"),
          mobPadMuteBtn: document.getElementById("mobPadMuteBtn"),
          mobPadSoloBtn: document.getElementById("mobPadSoloBtn"),
          mobileSectionsGrid: document.getElementById("mobileSectionsGrid"),
          mobileSetlistList: document.getElementById("mobileSetlistList"),
          clearSolosBtn: document.getElementById("clearSolosBtn"),
          tracksModeBtn: document.getElementById("tracksModeBtn"),
          busesBtn: document.getElementById("busesBtn"),
          padPlayerBtn: document.getElementById("padPlayerBtn"),
          muteMidiBtn: document.getElementById("muteMidiBtn"),
          loop1xBtn: document.getElementById("loop1xBtn"),
          loopInfBtn: document.getElementById("loopInfBtn"),
          masterStripHost: document.getElementById("masterStripHost"),
          mobileTabBar: document.getElementById("mobileTabBar"),
          transitionPopoverBackdrop: document.getElementById("transitionPopoverBackdrop"),
          transitionPopover: document.getElementById("transitionPopover"),
          midiCueTooltip: document.getElementById("midiCueTooltip"),
          offlineOverlay: document.getElementById("offlineOverlay"),
          offlineIconHost: document.getElementById("offlineIconHost"),
          offlineStatusText: document.getElementById("offlineStatusText"),
          offlineRetryBtn: document.getElementById("offlineRetryBtn")
        };

        let ws = null;
        let state = null;
        let lastSongIndex = -1;
        let waveform = { version: 0, duration: 0, peaks: [] };
        let artworkMap = {};
        let desktopMode = "tracks";
        let mobileTab = "mixer";
        let timelineMode = "waveform";
        let showBarBeatSub = false;
        let snapTime = 0;
        let snapBar = 1;
        let snapBeat = 1;
        let snapAtMs = performance.now();
        let activeDrags = new Set();
        let lastSetlistSig = "";
        let lastTrackSig = "";
        let lastBusSig = "";
        let lastPackSig = "";
        let lastSectionSig = "";
        let trackEls = new Map();
        let busEls = new Map();
        let masterRefs = null;
        let padStripRefs = null;
        let mobPadFader = null;
        let retryTimer = null;
        let offlineShowTimer = null;
        let isIntentionalUnload = false;
        let hoveredLaneMarker = null;
        let openTransitionSongIndex = null;
        let openTransitionAnchorEl = null;

        // Zoomed waveform browse state
        let userScrollOffset = 0;
        let lastWaveBrowseAt = 0;
        let waveWheelSeekTimer = null;
        let isDraggingWave = false;
        let waveDragStartX = 0;
        let waveDragStartOffset = 0;
        let waveDragMoved = false;

        try {
          const savedMode = localStorage.getItem("pb_remote_timeline_mode");
          if (savedMode === "waveform" || savedMode === "waveform-full" || savedMode === "progress" || savedMode === "none") {
            timelineMode = savedMode;
          }
        } catch (_) {}
        els.timelineModeSelect.value = timelineMode;

        function svgEl(tag, attrs) {
          const el = document.createElementNS(SVG_NS, tag);
          if (attrs) {
            for (const [k, v] of Object.entries(attrs)) {
              el.setAttribute(k, String(v));
            }
          }
          return el;
        }

        function setSvgChildren(target, node) {
          target.replaceChildren(node);
        }

        function makeRTZIcon(color) {
          const s = svgEl("svg", { viewBox: "0 0 24 24", fill: "none", stroke: color, "stroke-width": 1.4, "stroke-linecap": "round", "stroke-linejoin": "round" });
          s.appendChild(svgEl("line", { x1: 6, y1: 5, x2: 6, y2: 19 }));
          s.appendChild(svgEl("polygon", { points: "18,5 9,12 18,19", fill: "none" }));
          return s;
        }

        function makeStopIcon(color) {
          const s = svgEl("svg", { viewBox: "0 0 24 24", fill: "none", stroke: color, "stroke-width": 1.6, "stroke-linejoin": "round" });
          s.appendChild(svgEl("rect", { x: 6, y: 6, width: 12, height: 12, rx: 1.5 }));
          return s;
        }

        function makePlayIcon(color, isPlaying) {
          const s = svgEl("svg", { viewBox: "0 0 24 24", fill: "none", stroke: color, "stroke-width": 1.45, "stroke-linecap": "round", "stroke-linejoin": "round" });
          if (isPlaying) {
            s.appendChild(svgEl("rect", { x: 7, y: 5, width: 3.5, height: 14, rx: 0.8 }));
            s.appendChild(svgEl("rect", { x: 13.5, y: 5, width: 3.5, height: 14, rx: 0.8 }));
          } else {
            s.appendChild(svgEl("polygon", { points: "7,4.5 19,12 7,19.5", fill: "none" }));
          }
          return s;
        }

        function makeFadeIcon(color) {
          const s = svgEl("svg", { viewBox: "0 0 28 24", fill: "none", stroke: color, "stroke-width": 1.4, "stroke-linejoin": "round", "stroke-linecap": "round" });
          s.appendChild(svgEl("path", { d: "M3 4 L3 20 L25 20 Q10 18 3 4 Z" }));
          return s;
        }

        function makeFadersIcon() {
          const s = svgEl("svg", { viewBox: "0 0 24 24", fill: "none", stroke: "currentColor", "stroke-width": 1.7, "stroke-linecap": "round" });
          s.appendChild(svgEl("line", { x1: 6, y1: 4, x2: 6, y2: 20 }));
          s.appendChild(svgEl("line", { x1: 12, y1: 4, x2: 12, y2: 20 }));
          s.appendChild(svgEl("line", { x1: 18, y1: 4, x2: 18, y2: 20 }));
          s.appendChild(svgEl("line", { x1: 3.5, y1: 14, x2: 8.5, y2: 14, "stroke-width": 2.4 }));
          s.appendChild(svgEl("line", { x1: 9.5, y1: 8, x2: 14.5, y2: 8, "stroke-width": 2.4 }));
          s.appendChild(svgEl("line", { x1: 15.5, y1: 12, x2: 20.5, y2: 12, "stroke-width": 2.4 }));
          return s;
        }

        function makeRepeatIcon() {
          const s = svgEl("svg", { viewBox: "0 0 24 24", fill: "none", stroke: "currentColor", "stroke-width": 2, "stroke-linecap": "round", "stroke-linejoin": "round" });
          s.appendChild(svgEl("polyline", { points: "17 2 21 6 17 10" }));
          s.appendChild(svgEl("path", { d: "M3 11 V9 a3 3 0 0 1 3 -3 h15" }));
          s.appendChild(svgEl("polyline", { points: "7 22 3 18 7 14" }));
          s.appendChild(svgEl("path", { d: "M21 13 v2 a3 3 0 0 1 -3 3 H3" }));
          return s;
        }

        function makeSmallPlayOutline() {
          const s = svgEl("svg", { viewBox: "0 0 12 12", fill: "none", stroke: "#40E073", "stroke-width": 1.3, "stroke-linejoin": "round" });
          s.setAttribute("class", "song-card-play");
          s.appendChild(svgEl("polygon", { points: "2.5,1.8 10,6 2.5,10.2" }));
          return s;
        }

        function makeTransitionIconSvg(kind, gradId) {
          const stroke = gradId ? ("url(#" + gradId + ")") : "currentColor";
          const s = svgEl("svg", {
            viewBox: "0 0 20 20",
            fill: "none",
            stroke: stroke,
            "stroke-width": 2.15,
            "stroke-linecap": "round",
            "stroke-linejoin": "round"
          });
          if (gradId) {
            const defs = svgEl("defs", {});
            const lg = svgEl("linearGradient", { id: gradId, x1: "0%", y1: "0%", x2: "100%", y2: "100%" });
            lg.appendChild(svgEl("stop", { offset: "0%", "stop-color": "#40E073" }));
            lg.appendChild(svgEl("stop", { offset: "100%", "stop-color": "#40BFEF" }));
            defs.appendChild(lg);
            s.appendChild(defs);
          }
          if (kind === "Cue Next Song" || kind === "cueNextSong") {
            s.appendChild(svgEl("line", { x1: 3.6, y1: 10, x2: 15.8, y2: 10 }));
            s.appendChild(svgEl("polyline", { points: "11.2,5.3 16.0,10 11.2,14.7" }));
          } else if (kind === "Stay In Song" || kind === "stayInSong") {
            s.appendChild(svgEl("line", { x1: 2.8, y1: 10, x2: 13.2, y2: 10 }));
            s.appendChild(svgEl("polyline", { points: "8.8,5.6 13.4,10 8.8,14.4" }));
            s.appendChild(svgEl("line", { x1: 16.8, y1: 5.0, x2: 16.8, y2: 15.0 }));
          } else if (kind === "AutoLink" || kind === "autoLink") {
            const g = svgEl("g", { transform: "rotate(-45 10 10)" });
            g.appendChild(svgEl("path", { d: "M11.2 10.6 V10.0 A2.8 2.8 0 0 0 8.4 7.2 H5.2 A2.8 2.8 0 0 0 5.2 12.8 H8.0" }));
            g.appendChild(svgEl("path", { d: "M8.8 9.4 V10.0 A2.8 2.8 0 0 0 11.6 12.8 H14.8 A2.8 2.8 0 0 0 14.8 7.2 H12.0" }));
            s.appendChild(g);
          } else if (kind === "Overlap" || kind === "overlap") {
            s.appendChild(svgEl("rect", { x: 6.6, y: 7.8, width: 10.8, height: 8.0, rx: 1.9, "stroke-width": 1.95 }));
            s.appendChild(svgEl("path", { d: "M6.6 12.2 H4.5 a1.9 1.9 0 0 1 -1.9 -1.9 V6.1 a1.9 1.9 0 0 1 1.9 -1.9 h7.0 a1.9 1.9 0 0 1 1.9 1.9 V7.8", "stroke-width": 1.95 }));
          } else if (kind === "Crossfade" || kind === "crossfade") {
            s.appendChild(svgEl("path", { d: "M2.6 6.4 H5.4 C8.4 6.4 9.6 13.6 12.8 13.6 H14.4" }));
            s.appendChild(svgEl("path", { d: "M2.6 13.6 H5.4 C8.4 13.6 9.6 6.4 12.8 6.4 H14.4" }));
            s.appendChild(svgEl("polygon", { points: "13.6,3.6 18.0,6.4 13.6,9.2", fill: stroke, stroke: "none" }));
            s.appendChild(svgEl("polygon", { points: "13.6,10.8 18.0,13.6 13.6,16.4", fill: stroke, stroke: "none" }));
          } else if (kind === "Cue First Song" || kind === "cueFirstSong") {
            s.appendChild(svgEl("polyline", { points: "8.3,4.2 4.3,8.0 8.3,11.8" }));
            s.appendChild(svgEl("path", { d: "M4.8 8.0 H12.2 a3.6 3.6 0 0 1 0 7.2 H9.6" }));
          } else if (kind === "circle") {
            s.appendChild(svgEl("circle", { cx: 10, cy: 10, r: 6.5 }));
          } else if (kind === "metronome") {
            s.appendChild(svgEl("path", { d: "M6.2 16.4 L8.4 3.6 H11.6 L13.8 16.4 Z" }));
            s.appendChild(svgEl("line", { x1: 10, y1: 13.4, x2: 15.2, y2: 6.4 }));
          } else if (kind === "megaphone") {
            s.appendChild(svgEl("path", { d: "M3.8 12.0 V8.2 H6.8 L15.2 4.2 V16.0 L6.8 12.0 Z" }));
            s.appendChild(svgEl("path", { d: "M6.8 12.0 L7.9 16.2" }));
          } else if (kind === "checkmark") {
            s.appendChild(svgEl("polyline", { points: "4.0,10.5 8.2,14.6 16.0,5.6" }));
          }
          return s;
        }

        function computeTransitionMeta(song, isLastSong) {
          const t = song.transitionType || "Cue Next Song";
          const delaySec = Number(song.autoLinkDelaySeconds || 0);
          const delayMeasures = Math.max(1, Number(song.autoLinkDelayMeasures || 2));
          const isDelayedAutoLink = !isLastSong && t === "AutoLink" && (Boolean(song.continueClick) || delaySec > 0.001);
          const isContinuePadAvailable = isLastSong || t === "Cue Next Song" || t === "Stay In Song" || isDelayedAutoLink;
          const isContinueClickAvailable = isLastSong || t === "Cue Next Song" || t === "Stay In Song" || t === "AutoLink";
          const isAutoTransitionAvailable = !isLastSong && (t === "AutoLink" || t === "Overlap" || t === "Crossfade");
          const isContinuePad = Boolean(song.continuePad) && (isLastSong || t === "Cue Next Song" || t === "Stay In Song" || t === "Cue First Song" || isDelayedAutoLink);
          const isContinueClick = Boolean(song.continueClick) && !song.excludesClickAndGuide && isContinueClickAvailable;
          const isCueNextSection = Boolean(song.cueNextSongSection) && !song.excludesClickAndGuide && !isLastSong && ((t === "AutoLink" && !isDelayedAutoLink) || t === "Overlap" || t === "Crossfade");
          let delayBadgeText = "";
          if (isDelayedAutoLink) {
            if (song.continueClick) {
              delayBadgeText = delayMeasures + "b";
            } else if (Math.abs(Math.round(delaySec) - delaySec) < 0.01) {
              delayBadgeText = Math.round(delaySec) + "s";
            } else {
              delayBadgeText = delaySec.toFixed(1) + "s";
            }
          }
          const iconKind = isLastSong ? (t === "Stay In Song" ? "stayInSong" : "cueFirstSong") : t;
          let stateClass = "";
          if (isContinuePad && isContinueClick) stateClass = "is-pad-click";
          else if (isContinuePad) stateClass = "is-pad";
          else if (isContinueClick) stateClass = "is-click";
          else if (isCueNextSection) stateClass = "is-cue";
          return {
            t,
            delaySec,
            delayMeasures,
            isDelayedAutoLink,
            isContinuePadAvailable,
            isContinueClickAvailable,
            isAutoTransitionAvailable,
            isContinuePad,
            isContinueClick,
            isCueNextSection,
            delayBadgeText,
            iconKind,
            stateClass
          };
        }

        function formatDelayInputValue(song) {
          if (song.continueClick) {
            return String(Math.max(1, Number(song.autoLinkDelayMeasures || 2)));
          }
          const secs = Math.max(0, Number(song.autoLinkDelaySeconds || 0));
          return Math.abs(Math.round(secs) - secs) < 0.01 ? String(Math.round(secs)) : secs.toFixed(1);
        }

        function cleanKeyLabel(raw) {
          const k = String(raw || "").trim();
          if (!k || k === "—" || k === "--") return "";
          return k;
        }

        function populateLoopButton(btn, label) {
          const txt = document.createElement("span");
          txt.textContent = label;
          btn.replaceChildren(makeRepeatIcon(), txt);
        }

        setSvgChildren(els.tracksModeBtn, makeFadersIcon());
        populateLoopButton(els.loop1xBtn, "1x");
        populateLoopButton(els.loopInfBtn, "∞");
        populateLoopButton(els.mobLoop1xBtn, "1x");
        populateLoopButton(els.mobLoopInfBtn, "∞");
        setSvgChildren(els.rtzBtn, makeRTZIcon("#C5CAD3"));
        setSvgChildren(els.playBtn, makePlayIcon("#40E073", false));
        setSvgChildren(els.fadeBtn, makeFadeIcon("#C5CAD3"));
        setSvgChildren(els.mobRtzBtn, makeRTZIcon("#C5CAD3"));
        setSvgChildren(els.mobPlayBtn, makePlayIcon("#40E073", false));
        setSvgChildren(els.mobFadeBtn, makeFadeIcon("#C5CAD3"));

        function formatTime(sec) {
          const s = Math.max(0, Math.floor(sec || 0));
          const m = Math.floor(s / 60);
          const r = s % 60;
          return String(m).padStart(2, "0") + ":" + String(r).padStart(2, "0");
        }

        function formatShortTime(sec) {
          const s = Math.max(0, Math.floor(sec || 0));
          const m = Math.floor(s / 60);
          const r = s % 60;
          return m + ":" + String(r).padStart(2, "0");
        }

        function send(obj) {
          if (ws && ws.readyState === WebSocket.OPEN) {
            ws.send(JSON.stringify(obj));
          }
        }

        function makeWifiOffIcon() {
          const s = svgEl("svg", {
            width: 24,
            height: 24,
            viewBox: "0 0 24 24",
            fill: "none",
            stroke: "currentColor",
            "stroke-width": 2,
            "stroke-linecap": "round",
            "stroke-linejoin": "round"
          });
          s.appendChild(svgEl("line", { x1: 2, y1: 2, x2: 22, y2: 22 }));
          s.appendChild(svgEl("path", { d: "M8.5 16.5a5 5 0 0 1 7 0" }));
          s.appendChild(svgEl("path", { d: "M5 12.55a10.94 10.94 0 0 1 5.17-2.39" }));
          s.appendChild(svgEl("path", { d: "M16.72 11.06A10.94 10.94 0 0 1 19 12.55" }));
          s.appendChild(svgEl("path", { d: "M1.42 9a15.91 15.91 0 0 1 4.7-2.88" }));
          s.appendChild(svgEl("path", { d: "M10.71 5.05A16 16 0 0 1 22.58 9" }));
          s.appendChild(svgEl("circle", { cx: 12, cy: 20, r: 1, fill: "currentColor", stroke: "none" }));
          return s;
        }
        if (els.offlineIconHost) {
          els.offlineIconHost.replaceChildren(makeWifiOffIcon());
        }

        function hideLaneMarkerTooltip(redrawIfChanged) {
          const hadHover = hoveredLaneMarker !== null;
          hoveredLaneMarker = null;
          if (els.midiCueTooltip) els.midiCueTooltip.classList.add("hidden");
          if (redrawIfChanged && hadHover) drawWaveform();
        }

        function makeLaneTipShapeSvg(shape, color) {
          const s = svgEl("svg", { viewBox: "0 0 12 12" });
          s.setAttribute("class", "lane-tip-shape");
          if (shape === "circle") {
            s.appendChild(svgEl("circle", { cx: 6, cy: 6, r: 4.5, fill: color }));
          } else if (shape === "diamond") {
            s.appendChild(svgEl("polygon", { points: "6,1 11,6 6,11 1,6", fill: color }));
          } else {
            s.appendChild(svgEl("polygon", { points: "6,1.5 11,10 1,10", fill: color }));
          }
          return s;
        }

        function showLaneMarkerTooltip(marker, anchorClientX, laneTopViewportY) {
          const tip = els.midiCueTooltip;
          if (!tip || !marker) return;
          const wrap = document.createElement("div");
          wrap.className = "lane-tip-text";
          const titleEl = document.createElement("div");
          titleEl.className = "lane-tip-title";
          titleEl.textContent = marker.title;
          wrap.appendChild(titleEl);
          if (marker.sub) {
            const subEl = document.createElement("div");
            subEl.className = "lane-tip-sub";
            subEl.textContent = marker.sub;
            wrap.appendChild(subEl);
          }
          if (marker.desc) {
            const descEl = document.createElement("div");
            descEl.className = "lane-tip-desc";
            descEl.textContent = marker.desc;
            wrap.appendChild(descEl);
          }
          tip.replaceChildren(makeLaneTipShapeSvg(marker.shape, marker.color), wrap);
          tip.classList.remove("hidden");
          const tw = tip.offsetWidth || 140;
          const th = tip.offsetHeight || 28;
          const left = Math.max(8, Math.min(window.innerWidth - tw - 8, anchorClientX - tw / 2));
          const top = Math.max(8, laneTopViewportY - th - 8);
          tip.style.left = Math.round(left) + "px";
          tip.style.top = Math.round(top) + "px";
        }

        function laneMarkerExistsInState(marker) {
          if (!marker || !state) return false;
          if (marker.kind === "auto") {
            return Array.isArray(state.automationPoints) && state.automationPoints.some((p) => ("auto:" + p.id) === marker.key);
          }
          if (marker.kind === "dir") {
            return Array.isArray(state.directionalCues) && state.directionalCues.some((c) => ("dir:" + c.id) === marker.key);
          }
          if (marker.kind === "smpte") {
            return Boolean(state.smpteCue && ("smpte:" + state.smpteCue.id) === marker.key);
          }
          if (marker.kind === "midi") {
            return Array.isArray(state.midiCues) && state.midiCues.some((c) => ("midi:" + c.id) === marker.key);
          }
          return false;
        }

        function connect() {
          if (retryTimer) { clearTimeout(retryTimer); retryTimer = null; }
          const proto = location.protocol === "https:" ? "wss://" : "ws://";
          const sock = new WebSocket(proto + location.host + "/ws");
          ws = sock;
          els.connText.textContent = "Connecting";
          els.connBadge.className = "conn-indicator";

          sock.addEventListener("open", () => {
            if (sock !== ws) return;
            if (offlineShowTimer) { clearTimeout(offlineShowTimer); offlineShowTimer = null; }
            if (retryTimer) { clearTimeout(retryTimer); retryTimer = null; }
            els.offlineOverlay.classList.remove("visible");
            els.offlineStatusText.textContent = "Attempting to reconnect...";
            els.connText.textContent = "Connected";
            els.connBadge.className = "conn-indicator ok";
          });

          sock.addEventListener("close", () => {
            if (sock !== ws || isIntentionalUnload) return;
            els.connText.textContent = "Offline";
            els.connBadge.className = "conn-indicator";
            closeTransitionPopover();
            hideLaneMarkerTooltip(false);
            els.offlineStatusText.textContent = "Attempting to reconnect...";
            if (!els.offlineOverlay.classList.contains("visible") && !offlineShowTimer) {
              offlineShowTimer = setTimeout(() => {
                offlineShowTimer = null;
                if (!isIntentionalUnload) els.offlineOverlay.classList.add("visible");
              }, 350);
            }
            if (retryTimer) clearTimeout(retryTimer);
            retryTimer = setTimeout(connect, 1800);
          });

          sock.addEventListener("message", (ev) => {
            if (sock !== ws) return;
            let msg;
            try { msg = JSON.parse(ev.data); } catch (_) { return; }
            if (!msg || !msg.type) return;

            if (msg.type === "authRequired") {
              els.authCard.classList.remove("hidden");
              return;
            }
            if (msg.type === "authFailed") {
              els.authCard.classList.remove("hidden");
              els.authError.textContent = msg.error || "Incorrect password";
              return;
            }
            if (msg.type === "authOk") {
              els.authCard.classList.add("hidden");
              els.authError.textContent = "";
              return;
            }
            if (msg.type === "waveform") {
              waveform = {
                version: msg.version || 0,
                duration: msg.duration || 0,
                peaks: Array.isArray(msg.peaks) ? msg.peaks : []
              };
              drawWaveform();
              return;
            }
            if (msg.type === "artwork") {
              if (msg.images && typeof msg.images === "object") {
                artworkMap = msg.images;
                applyArtworkToCards();
              }
              return;
            }
            if (msg.type === "meters") {
              applyMeters(msg);
              return;
            }
            if (msg.type === "state") {
              els.authCard.classList.add("hidden");
              if (typeof msg.currentSongIndex === "number" && msg.currentSongIndex !== lastSongIndex) {
                lastSongIndex = msg.currentSongIndex;
                userScrollOffset = 0;
              }
              state = msg;
              snapTime = msg.currentTime || 0;
              snapBar = msg.currentBar || 1;
              snapBeat = msg.currentBeat || 1;
              snapAtMs = performance.now();
              renderState();
            }
          });
        }

        function currentInterpolatedTransport() {
          if (!state) return { time: 0, bar: 1, beat: 1 };
          if (!state.isPlaying) return { time: snapTime, bar: snapBar, beat: snapBeat };
          const elapsed = Math.max(0, (performance.now() - snapAtMs) / 1000);
          const time = Math.min(state.duration || (snapTime + elapsed), snapTime + elapsed);
          const bpm = state.bpm > 20 ? state.bpm : 120;
          const num = Math.max(1, state.timeSignatureNumerator || 4);
          const den = Math.max(1, state.timeSignatureDenominator || 4);
          const secPerBeat = (60.0 / bpm) * (4.0 / den);
          const beatDelta = Math.floor(elapsed / Math.max(0.05, secPerBeat));
          const totalZeroBeat = (Math.max(1, snapBar) - 1) * num + (Math.max(1, snapBeat) - 1) + beatDelta;
          return {
            time,
            bar: Math.floor(totalZeroBeat / num) + 1,
            beat: (totalZeroBeat % num) + 1
          };
        }

        function createVerticalFader(opts) {
          const well = document.createElement("div");
          well.className = "vfader-well";

          const ticks = document.createElement("div");
          ticks.className = "vfader-ticks";
          for (const pct of TICK_PERCENTS) {
            const f = pct / 100;
            const pair = document.createElement("div");
            pair.className = "vfader-tick-pair" + (pct === 80 ? " unity" : "");
            pair.style.bottom = "calc(" + f + " * (100% - 32px) + 16px)";
            const l = document.createElement("span"); l.className = "vfader-tick";
            const r = document.createElement("span"); r.className = "vfader-tick";
            pair.appendChild(l);
            pair.appendChild(r);
            ticks.appendChild(pair);
          }

          const groove = document.createElement("div");
          groove.className = "vfader-groove";

          const vuWrap = document.createElement("div");
          vuWrap.className = "vfader-vu-wrap";
          const vuColL = document.createElement("div"); vuColL.className = "vu-col";
          const vuMaskL = document.createElement("div"); vuMaskL.className = "vu-mask";
          vuColL.appendChild(vuMaskL);
          const vuColR = document.createElement("div"); vuColR.className = "vu-col";
          const vuMaskR = document.createElement("div"); vuMaskR.className = "vu-mask";
          vuColR.appendChild(vuMaskR);
          vuWrap.appendChild(vuColL);
          vuWrap.appendChild(vuColR);

          const cap = document.createElement("div");
          cap.className = "vfader-cap" + (opts.isClick ? " click" : "");
          const capLine = document.createElement("div");
          capLine.className = "vfader-cap-line";
          cap.appendChild(capLine);

          well.appendChild(ticks);
          well.appendChild(groove);
          well.appendChild(vuWrap);
          well.appendChild(cap);

          let currentValue = 0.8;
          function setValue(val) {
            const v = Math.max(0, Math.min(1, Number.isFinite(val) ? val : 0));
            currentValue = v;
            cap.style.setProperty("--v", String(v));
          }

          let pointerActive = false;
          let engaged = false;
          let startY = 0;
          let startVal = 0.8;
          let lastSentAt = 0;
          let lastTapAt = 0;
          let lastResetAt = 0;

          function resetToDefault() {
            const now = performance.now();
            if (now - lastResetAt < 250) return;
            lastResetAt = now;
            const def = opts.getDefault ? opts.getDefault() : 0.8;
            setValue(def);
            opts.onChange(def);
            if (opts.onCommit) opts.onCommit(def);
          }

          cap.addEventListener("pointerdown", (e) => {
            e.preventDefault();
            e.stopPropagation();
            pointerActive = true;
            engaged = false;
            startY = e.clientY;
            startVal = currentValue;
            try { cap.setPointerCapture(e.pointerId); } catch (_) {}
          });

          cap.addEventListener("pointermove", (e) => {
            if (!pointerActive) return;
            e.preventDefault();
            const dy = startY - e.clientY;
            if (!engaged) {
              if (Math.abs(dy) < DEADZONE_PX) return;
              engaged = true;
              activeDrags.add(opts.id);
            }
            const travel = Math.max(1, well.getBoundingClientRect().height - 32);
            const nextVal = Math.max(0, Math.min(1, startVal + dy / travel));
            setValue(nextVal);
            const now = performance.now();
            if (now - lastSentAt >= 28) {
              opts.onChange(nextVal);
              lastSentAt = now;
            }
          });

          function endDrag(e) {
            if (!pointerActive) return;
            const wasEngaged = engaged;
            pointerActive = false;
            engaged = false;
            activeDrags.delete(opts.id);
            try { cap.releasePointerCapture(e.pointerId); } catch (_) {}
            if (wasEngaged) {
              opts.onChange(currentValue);
              if (opts.onCommit) opts.onCommit(currentValue);
              lastTapAt = 0;
            } else {
              const now = performance.now();
              if (now - lastTapAt < DBLTAP_MS) {
                lastTapAt = 0;
                resetToDefault();
              } else {
                lastTapAt = now;
              }
            }
          }

          cap.addEventListener("pointerup", endDrag);
          cap.addEventListener("pointercancel", (e) => {
            if (!pointerActive) return;
            pointerActive = false;
            engaged = false;
            activeDrags.delete(opts.id);
            try { cap.releasePointerCapture(e.pointerId); } catch (_) {}
          });
          cap.addEventListener("dblclick", (e) => {
            e.preventDefault();
            e.stopPropagation();
            resetToDefault();
          });

          setValue(0.8);
          return { el: well, cap, vuMaskL, vuMaskR, setValue };
        }

        function createPanBar(opts) {
          const bar = document.createElement("div");
          bar.className = "pan-bar";
          const center = document.createElement("div");
          center.className = "pan-center";
          const thumb = document.createElement("div");
          thumb.className = "pan-thumb";
          bar.appendChild(center);
          bar.appendChild(thumb);

          let currentPan = 0;
          function setPan(val) {
            const p = Math.max(-1, Math.min(1, Number.isFinite(val) ? val : 0));
            currentPan = p;
            thumb.style.left = (50 + p * 42) + "%";
          }

          let dragging = false;
          let engaged = false;
          let startX = 0;
          let startPan = 0;
          let lastSentAt = 0;
          let lastTapAt = 0;
          let lastResetAt = 0;

          function resetCenter() {
            const now = performance.now();
            if (now - lastResetAt < 250) return;
            lastResetAt = now;
            setPan(0);
            opts.onChange(0);
            if (opts.onCommit) opts.onCommit(0);
          }

          bar.addEventListener("pointerdown", (e) => {
            e.preventDefault();
            e.stopPropagation();
            dragging = true;
            engaged = false;
            startX = e.clientX;
            startPan = currentPan;
            try { bar.setPointerCapture(e.pointerId); } catch (_) {}
          });

          bar.addEventListener("pointermove", (e) => {
            if (!dragging) return;
            e.preventDefault();
            const dx = e.clientX - startX;
            if (!engaged) {
              if (Math.abs(dx) < DEADZONE_PX) return;
              engaged = true;
              activeDrags.add(opts.id);
            }
            const travel = Math.max(1, bar.getBoundingClientRect().width - 6);
            const p = Math.max(-1, Math.min(1, startPan + (dx / travel) * 2));
            setPan(p);
            const now = performance.now();
            if (now - lastSentAt >= 32) {
              opts.onChange(p);
              lastSentAt = now;
            }
          });

          function endDrag(e) {
            if (!dragging) return;
            const wasEngaged = engaged;
            dragging = false;
            engaged = false;
            activeDrags.delete(opts.id);
            try { bar.releasePointerCapture(e.pointerId); } catch (_) {}
            if (wasEngaged) {
              opts.onChange(currentPan);
              if (opts.onCommit) opts.onCommit(currentPan);
              lastTapAt = 0;
            } else {
              const now = performance.now();
              if (now - lastTapAt < DBLTAP_MS) {
                lastTapAt = 0;
                resetCenter();
              } else {
                lastTapAt = now;
              }
            }
          }

          bar.addEventListener("pointerup", endDrag);
          bar.addEventListener("pointercancel", (e) => {
            if (!dragging) return;
            dragging = false;
            engaged = false;
            activeDrags.delete(opts.id);
            try { bar.releasePointerCapture(e.pointerId); } catch (_) {}
          });
          bar.addEventListener("dblclick", (e) => {
            e.preventDefault();
            e.stopPropagation();
            resetCenter();
          });

          setPan(0);
          return { el: bar, setPan };
        }

        function createHorizontalFader(opts) {
          const track = document.createElement("div");
          track.className = "hfader-track";
          const groove = document.createElement("div");
          groove.className = "hfader-groove";
          const cap = document.createElement("div");
          cap.className = "hfader-cap";
          const line = document.createElement("div");
          line.className = "hfader-cap-line";
          cap.appendChild(line);
          track.appendChild(groove);
          track.appendChild(cap);

          let currentValue = 0.8;
          function setValue(val) {
            const v = Math.max(0, Math.min(1, Number.isFinite(val) ? val : 0));
            currentValue = v;
            cap.style.setProperty("--v", String(v));
          }

          let pointerActive = false;
          let engaged = false;
          let startX = 0;
          let startVal = 0.8;
          let lastSentAt = 0;
          let lastTapAt = 0;
          let lastResetAt = 0;

          function resetToDefault() {
            const now = performance.now();
            if (now - lastResetAt < 250) return;
            lastResetAt = now;
            const def = opts.getDefault ? opts.getDefault() : 0.8;
            setValue(def);
            opts.onChange(def);
            if (opts.onCommit) opts.onCommit(def);
          }

          cap.addEventListener("pointerdown", (e) => {
            e.preventDefault();
            e.stopPropagation();
            pointerActive = true;
            engaged = false;
            startX = e.clientX;
            startVal = currentValue;
            try { cap.setPointerCapture(e.pointerId); } catch (_) {}
          });

          cap.addEventListener("pointermove", (e) => {
            if (!pointerActive) return;
            e.preventDefault();
            const dx = e.clientX - startX;
            if (!engaged) {
              if (Math.abs(dx) < DEADZONE_PX) return;
              engaged = true;
              activeDrags.add(opts.id);
            }
            const travel = Math.max(1, track.getBoundingClientRect().width - 18);
            const nextVal = Math.max(0, Math.min(1, startVal + dx / travel));
            setValue(nextVal);
            const now = performance.now();
            if (now - lastSentAt >= 28) {
              opts.onChange(nextVal);
              lastSentAt = now;
            }
          });

          function endDrag(e) {
            if (!pointerActive) return;
            const wasEngaged = engaged;
            pointerActive = false;
            engaged = false;
            activeDrags.delete(opts.id);
            try { cap.releasePointerCapture(e.pointerId); } catch (_) {}
            if (wasEngaged) {
              opts.onChange(currentValue);
              if (opts.onCommit) opts.onCommit(currentValue);
              lastTapAt = 0;
            } else {
              const now = performance.now();
              if (now - lastTapAt < DBLTAP_MS) {
                lastTapAt = 0;
                resetToDefault();
              } else {
                lastTapAt = now;
              }
            }
          }

          cap.addEventListener("pointerup", endDrag);
          cap.addEventListener("pointercancel", (e) => {
            if (!pointerActive) return;
            pointerActive = false;
            engaged = false;
            activeDrags.delete(opts.id);
            try { cap.releasePointerCapture(e.pointerId); } catch (_) {}
          });
          cap.addEventListener("dblclick", (e) => {
            e.preventDefault();
            e.stopPropagation();
            resetToDefault();
          });

          setValue(0.8);
          return { el: track, setValue };
        }

        function buildStaticStrips() {
          const masterFader = createVerticalFader({
            id: "masterVol",
            isClick: false,
            getDefault: () => 0.8,
            onChange: (v) => send({ type: "setMasterVolume", volume: v }),
            onCommit: (v) => send({ type: "setMasterVolume", volume: v })
          });
          const masterLabel = document.createElement("div");
          masterLabel.className = "master-label";
          masterLabel.textContent = "Master";
          els.masterStripHost.replaceChildren(masterFader.el, masterLabel);
          masterRefs = { fader: masterFader };

          const padSoloBtn = document.createElement("button");
          padSoloBtn.type = "button";
          padSoloBtn.className = "solo-circle";
          padSoloBtn.textContent = "S";
          padSoloBtn.addEventListener("click", () => send({ type: "togglePadSolo" }));

          const padPanSlot = document.createElement("div");
          padPanSlot.id = "padPanSlot";
          const padPan = createPanBar({
            id: "padPan",
            onChange: (p) => send({ type: "setPadPan", pan: p }),
            onCommit: () => send({ type: "commitPadMix" })
          });
          padPanSlot.appendChild(padPan.el);

          const padFader = createVerticalFader({
            id: "padVol",
            isClick: false,
            getDefault: () => (state ? state.defaultFaderLevel : 0.8),
            onChange: (v) => send({ type: "setPadVolume", volume: v }),
            onCommit: () => send({ type: "commitPadMix" })
          });

          const padNameBtn = document.createElement("button");
          padNameBtn.type = "button";
          padNameBtn.className = "strip-name-btn";
          padNameBtn.textContent = "Pad";
          padNameBtn.addEventListener("click", () => send({ type: "togglePadMute" }));

          els.padStripHost.replaceChildren(padSoloBtn, padPanSlot, padFader.el, padNameBtn);
          padStripRefs = { strip: els.padStripHost, soloBtn: padSoloBtn, pan: padPan, fader: padFader, nameBtn: padNameBtn };

          mobPadFader = createHorizontalFader({
            id: "mobPadVol",
            getDefault: () => (state ? state.defaultFaderLevel : 0.8),
            onChange: (v) => send({ type: "setPadVolume", volume: v }),
            onCommit: () => send({ type: "commitPadMix" })
          });
          els.mobPadVolSlot.replaceChildren(mobPadFader.el);

          function populatePadGrid(container) {
            container.replaceChildren();
            for (const key of PAD_KEYS_TOP.concat(PAD_KEYS_BOT)) {
              const b = document.createElement("button");
              b.type = "button";
              b.className = "pad-key";
              b.dataset.key = key;
              b.textContent = key;
              b.addEventListener("click", () => send({ type: "setPadKey", padKey: key }));
              container.appendChild(b);
            }
          }
          populatePadGrid(els.padKeyGrid);
          populatePadGrid(els.mobPadKeyGrid);
        }

        buildStaticStrips();

        function syncResponsiveViews() {
          const isMobile = window.innerWidth < 900;
          if (isMobile) {
            els.tracksScroller.classList.toggle("hidden", mobileTab !== "mixer");
            els.busesScroller.classList.toggle("hidden", mobileTab !== "buses");
            els.padBay.classList.add("hidden");
          } else {
            els.tracksScroller.classList.toggle("hidden", desktopMode !== "tracks");
            els.busesScroller.classList.toggle("hidden", desktopMode !== "buses");
            els.padBay.classList.toggle("hidden", desktopMode !== "pad");
          }
          els.tracksModeBtn.classList.toggle("active", desktopMode === "tracks");
          els.busesBtn.classList.toggle("active", desktopMode === "buses");
          els.padPlayerBtn.classList.toggle("active", desktopMode === "pad");
          for (const btn of els.mobileTabBar.querySelectorAll(".mob-tab-btn")) {
            btn.classList.toggle("active", btn.dataset.tab === mobileTab);
          }
        }

        function setDesktopMode(mode) {
          desktopMode = mode;
          syncResponsiveViews();
        }

        function setMobileTab(tab) {
          mobileTab = tab;
          els.consoleRoot.dataset.mobileTab = tab;
          syncResponsiveViews();
        }

        function setTimelineMode(mode) {
          timelineMode = mode;
          els.timelineModeSelect.value = mode;
          els.timelineBay.classList.toggle("mode-progress", mode === "progress");
          els.timelineBay.classList.toggle("mode-none", mode === "none");
          try { localStorage.setItem("pb_remote_timeline_mode", mode); } catch (_) {}
          if (mode === "waveform" || mode === "waveform-full") drawWaveform();
          else if (mode === "progress") renderProgressSections();
        }
        setTimelineMode(timelineMode);
        syncResponsiveViews();

        function switchToViewMode(nextMode) {
          try { localStorage.setItem("pb_remote_view_mode", nextMode); } catch (_) {}
          if (nextMode === "classic" || nextMode === "simple") {
            isIntentionalUnload = true;
            if (offlineShowTimer) { clearTimeout(offlineShowTimer); offlineShowTimer = null; }
            if (retryTimer) { clearTimeout(retryTimer); retryTimer = null; }
            location.replace("/?view=" + nextMode);
          }
        }

        function applyArtworkToCards() {
          for (const card of els.setlistCarousel.querySelectorAll(".song-card:not(.placeholder)")) {
            const sid = card.dataset.songId;
            const artBox = card.querySelector(".song-art");
            if (!artBox) continue;
            const url = artworkMap[sid];
            let img = artBox.querySelector("img");
            if (url) {
              if (!img) {
                img = document.createElement("img");
                img.alt = "";
                artBox.insertBefore(img, artBox.firstChild);
              }
              if (img.src !== url) img.src = url;
              artBox.classList.add("has-art");
            } else {
              if (img) img.remove();
              artBox.classList.remove("has-art");
            }
          }
          for (const row of els.mobileSetlistList.querySelectorAll(".mob-song-row")) {
            const sid = row.dataset.songId;
            const thumb = row.querySelector(".mob-song-thumb");
            if (!thumb) continue;
            const url = artworkMap[sid];
            let img = thumb.querySelector("img");
            if (url) {
              if (!img) {
                img = document.createElement("img");
                img.alt = "";
                thumb.appendChild(img);
              }
              if (img.src !== url) img.src = url;
            } else if (img) {
              img.remove();
            }
          }
        }

        function positionTransitionPopover(anchorEl) {
          const pop = els.transitionPopover;
          if (!pop || !anchorEl) return;
          const vw = window.innerWidth;
          const vh = window.innerHeight;
          const popW = Math.min(268, vw - 16);
          pop.style.width = popW + "px";
          const popH = pop.offsetHeight || 280;
          if (vw < 600) {
            pop.style.left = Math.round((vw - popW) / 2) + "px";
            const rect = anchorEl.getBoundingClientRect();
            const belowTop = rect.bottom + 8;
            const top = (belowTop + popH <= vh - 8) ? belowTop : Math.max(8, vh - popH - 8);
            pop.style.top = Math.round(top) + "px";
            return;
          }
          const rect = anchorEl.getBoundingClientRect();
          let left = rect.left + rect.width / 2 - popW / 2;
          left = Math.max(8, Math.min(vw - popW - 8, left));
          let top = rect.bottom + 8;
          if (top + popH > vh - 8) {
            top = Math.max(8, Math.min(vh - popH - 8, rect.top - popH - 8));
          }
          pop.style.left = Math.round(left) + "px";
          pop.style.top = Math.round(top) + "px";
        }

        function closeTransitionPopover() {
          openTransitionSongIndex = null;
          openTransitionAnchorEl = null;
          els.transitionPopover.classList.add("hidden");
          els.transitionPopoverBackdrop.classList.add("hidden");
        }

        function makeTransitionOptionRow(kind, title, isSelected, onClick) {
          const btn = document.createElement("button");
          btn.type = "button";
          btn.className = "tp-row";
          btn.addEventListener("click", onClick);
          const iconWrap = document.createElement("span");
          iconWrap.className = "tp-icon";
          iconWrap.appendChild(makeTransitionIconSvg(kind, null));
          const label = document.createElement("span");
          label.className = "tp-label";
          label.textContent = title;
          btn.appendChild(iconWrap);
          btn.appendChild(label);
          if (isSelected) {
            const chk = document.createElement("span");
            chk.className = "tp-check";
            chk.appendChild(makeTransitionIconSvg("checkmark", null));
            btn.appendChild(chk);
          }
          return btn;
        }

        function makeTransitionSwitchRow(kind, iconColorClass, title, isEnabled, isChecked, onToggle) {
          const row = document.createElement("div");
          row.className = "tp-row-static" + (isEnabled ? "" : " disabled");
          const iconWrap = document.createElement("span");
          iconWrap.className = "tp-icon " + (isEnabled ? iconColorClass : "muted");
          iconWrap.appendChild(makeTransitionIconSvg(kind, null));
          const label = document.createElement("span");
          label.className = "tp-label";
          label.textContent = title;
          const sw = document.createElement("button");
          sw.type = "button";
          sw.className = "tp-switch";
          sw.setAttribute("role", "switch");
          sw.setAttribute("aria-label", title);
          sw.setAttribute("aria-checked", (isEnabled && isChecked) ? "true" : "false");
          sw.disabled = !isEnabled;
          const thumb = document.createElement("span");
          thumb.className = "tp-switch-thumb";
          sw.appendChild(thumb);
          sw.addEventListener("click", () => {
            if (!isEnabled) return;
            onToggle(!(isEnabled && isChecked));
          });
          row.appendChild(iconWrap);
          row.appendChild(label);
          row.appendChild(sw);
          return row;
        }

        function makeTransitionDivider() {
          const d = document.createElement("div");
          d.className = "tp-divider";
          return d;
        }

        function renderTransitionPopoverContent() {
          if (openTransitionSongIndex === null || !state || !Array.isArray(state.setlist)) return;
          const songs = state.setlist;
          const idx = openTransitionSongIndex;
          if (idx < 0 || idx >= songs.length) {
            closeTransitionPopover();
            return;
          }
          const song = songs[idx];
          const nextSong = (idx + 1 < songs.length) ? songs[idx + 1] : null;
          const isLastSong = idx >= songs.length - 1;
          const meta = computeTransitionMeta(song, isLastSong);

          const activeEl = document.activeElement;
          const prevDelayInput = els.transitionPopover.querySelector(".tp-delay-input");
          const keepDelayFocus = Boolean(prevDelayInput && activeEl === prevDelayInput);
          const preservedDelayText = keepDelayFocus ? prevDelayInput.value : null;

          const frag = document.createDocumentFragment();
          if (isLastSong) {
            frag.appendChild(makeTransitionOptionRow("cueFirstSong", "Cue First Song", meta.t !== "Stay In Song", () => {
              send({ type: "setSongTransition", songIndex: idx, transitionType: "Cue First Song" });
              closeTransitionPopover();
            }));
            frag.appendChild(makeTransitionOptionRow("stayInSong", "Stay In Song", meta.t === "Stay In Song", () => {
              send({ type: "setSongTransition", songIndex: idx, transitionType: "Stay In Song" });
              closeTransitionPopover();
            }));
            frag.appendChild(makeTransitionDivider());
            frag.appendChild(makeTransitionSwitchRow("circle", "green", "Continue Pad", true, !!song.continuePad, (val) => {
              send({ type: "setSongContinuePad", songIndex: idx, boolValue: val });
            }));
            frag.appendChild(makeTransitionSwitchRow("metronome", "cyan", "Continue Click", true, !!song.continueClick, (val) => {
              send({ type: "setSongContinueClick", songIndex: idx, boolValue: val });
            }));
          } else {
            frag.appendChild(makeTransitionOptionRow("cueNextSong", "Cue Next Song", meta.t === "Cue Next Song", () => {
              send({ type: "setSongTransition", songIndex: idx, transitionType: "Cue Next Song" });
              closeTransitionPopover();
            }));
            frag.appendChild(makeTransitionOptionRow("stayInSong", "Stay In Song", meta.t === "Stay In Song", () => {
              send({ type: "setSongTransition", songIndex: idx, transitionType: "Stay In Song" });
              closeTransitionPopover();
            }));
            frag.appendChild(makeTransitionDivider());
            frag.appendChild(makeTransitionSwitchRow("circle", "green", "Continue Pad", meta.isContinuePadAvailable, !!song.continuePad, (val) => {
              send({ type: "setSongContinuePad", songIndex: idx, boolValue: val });
            }));
            if (meta.isContinuePadAvailable && song.continuePad) {
              const panel = document.createElement("div");
              panel.className = "tp-panel";
              const pt = document.createElement("div");
              pt.className = "tp-panel-title";
              pt.textContent = "Pad Key During Pause";
              const row = document.createElement("div");
              row.className = "tp-pill-row";
              const key1 = cleanKeyLabel(song.musicalKey);
              const key2 = nextSong ? cleanKeyLabel(nextSong.musicalKey) : "";
              const src = song.continuePadKeySource || (song.transitionType === "Stay In Song" ? "Current Song" : "Next Song");
              const p1 = document.createElement("button");
              p1.type = "button";
              p1.className = "tp-pill" + (src === "Current Song" ? " selected-green" : "");
              p1.textContent = key1 ? ("Song 1 (" + key1 + ")") : "Song 1";
              p1.addEventListener("click", () => send({ type: "setSongContinuePadKeySource", songIndex: idx, targetSource: "Current Song" }));
              const p2 = document.createElement("button");
              p2.type = "button";
              p2.className = "tp-pill" + (src !== "Current Song" ? " selected-green" : "");
              p2.textContent = key2 ? ("Song 2 (" + key2 + ")") : "Song 2";
              p2.addEventListener("click", () => send({ type: "setSongContinuePadKeySource", songIndex: idx, targetSource: "Next Song" }));
              row.appendChild(p1);
              row.appendChild(p2);
              panel.appendChild(pt);
              panel.appendChild(row);
              frag.appendChild(panel);
            }
            frag.appendChild(makeTransitionSwitchRow("metronome", "cyan", "Continue Click", meta.isContinueClickAvailable, !!song.continueClick, (val) => {
              send({ type: "setSongContinueClick", songIndex: idx, boolValue: val });
            }));
            if (meta.t === "AutoLink" && song.continueClick) {
              const panel = document.createElement("div");
              panel.className = "tp-panel";
              const pt = document.createElement("div");
              pt.className = "tp-panel-title";
              pt.textContent = "Click Tempo During Delay";
              const row = document.createElement("div");
              row.className = "tp-pill-row";
              const bpm1 = Math.round(Number(song.bpm || 120));
              const bpm2 = Math.round(Number((nextSong && nextSong.bpm) || 120));
              const src = song.autoLinkClickTempoSource || "Current Song";
              const p1 = document.createElement("button");
              p1.type = "button";
              p1.className = "tp-pill" + (src === "Current Song" ? " selected-cyan" : "");
              p1.textContent = "Song 1 (" + bpm1 + ")";
              p1.addEventListener("click", () => send({ type: "setSongAutoLinkClickTempoSource", songIndex: idx, targetSource: "Current Song" }));
              const p2 = document.createElement("button");
              p2.type = "button";
              p2.className = "tp-pill" + (src === "Next Song" ? " selected-cyan" : "");
              p2.textContent = "Song 2 (" + bpm2 + ")";
              p2.addEventListener("click", () => send({ type: "setSongAutoLinkClickTempoSource", songIndex: idx, targetSource: "Next Song" }));
              row.appendChild(p1);
              row.appendChild(p2);
              panel.appendChild(pt);
              panel.appendChild(row);
              frag.appendChild(panel);
            }
            frag.appendChild(makeTransitionDivider());
            frag.appendChild(makeTransitionOptionRow("autoLink", "AutoLink", meta.t === "AutoLink", () => {
              send({ type: "setSongTransition", songIndex: idx, transitionType: "AutoLink" });
            }));
            if (meta.t === "AutoLink") {
              const dRow = document.createElement("div");
              dRow.className = "tp-delay-row";
              const dLabel = document.createElement("span");
              dLabel.className = "tp-delay-label";
              dLabel.textContent = "Start Delay";
              const dCtrls = document.createElement("div");
              dCtrls.className = "tp-delay-controls";
              const minusBtn = document.createElement("button");
              minusBtn.type = "button";
              minusBtn.className = "tp-step-btn";
              minusBtn.textContent = "-";
              minusBtn.addEventListener("click", () => {
                if (song.continueClick) {
                  const nextVal = Math.max(1, Math.min(32, meta.delayMeasures - 1));
                  send({ type: "setSongAutoLinkDelayMeasures", songIndex: idx, delayMeasures: nextVal });
                } else {
                  const nextVal = Math.max(0, Math.min(120, Math.round(meta.delaySec - 1)));
                  send({ type: "setSongAutoLinkDelaySeconds", songIndex: idx, delaySeconds: nextVal });
                }
              });
              const inputWrap = document.createElement("div");
              inputWrap.className = "tp-delay-input-wrap";
              const input = document.createElement("input");
              input.type = "text";
              input.setAttribute("inputmode", song.continueClick ? "numeric" : "decimal");
              input.className = "tp-delay-input";
              input.value = preservedDelayText !== null ? preservedDelayText : formatDelayInputValue(song);
              input.addEventListener("input", () => {
                if (song.continueClick) {
                  const digits = input.value.replace(/[^0-9]/g, "");
                  if (digits.length > 0) {
                    const v = Math.max(1, Math.min(32, parseInt(digits, 10)));
                    if (!Number.isNaN(v)) send({ type: "setSongAutoLinkDelayMeasures", songIndex: idx, delayMeasures: v });
                  }
                } else {
                  const clean = input.value.replace(/[^0-9.]/g, "");
                  if (clean.length > 0) {
                    const v = Math.max(0, Math.min(120, parseFloat(clean)));
                    if (!Number.isNaN(v)) send({ type: "setSongAutoLinkDelaySeconds", songIndex: idx, delaySeconds: v });
                  }
                }
              });
              input.addEventListener("keydown", (ev) => {
                if (ev.key === "Enter") {
                  ev.preventDefault();
                  input.blur();
                }
              });
              input.addEventListener("blur", () => {
                const latest = (state && Array.isArray(state.setlist) && state.setlist[idx]) ? state.setlist[idx] : song;
                input.value = formatDelayInputValue(latest);
              });
              const unit = document.createElement("span");
              unit.className = "tp-delay-unit";
              unit.textContent = song.continueClick ? (meta.delayMeasures === 1 ? "bar" : "bars") : "s";
              inputWrap.appendChild(input);
              inputWrap.appendChild(unit);
              const plusBtn = document.createElement("button");
              plusBtn.type = "button";
              plusBtn.className = "tp-step-btn";
              plusBtn.textContent = "+";
              plusBtn.addEventListener("click", () => {
                if (song.continueClick) {
                  const nextVal = Math.max(1, Math.min(32, meta.delayMeasures + 1));
                  send({ type: "setSongAutoLinkDelayMeasures", songIndex: idx, delayMeasures: nextVal });
                } else {
                  const nextVal = Math.max(0, Math.min(120, Math.round(meta.delaySec + 1)));
                  send({ type: "setSongAutoLinkDelaySeconds", songIndex: idx, delaySeconds: nextVal });
                }
              });
              dCtrls.appendChild(minusBtn);
              dCtrls.appendChild(inputWrap);
              dCtrls.appendChild(plusBtn);
              dRow.appendChild(dLabel);
              dRow.appendChild(dCtrls);
              frag.appendChild(dRow);
            }
            frag.appendChild(makeTransitionOptionRow("overlap", "Overlap", meta.t === "Overlap", () => {
              send({ type: "setSongTransition", songIndex: idx, transitionType: "Overlap" });
              closeTransitionPopover();
            }));
            frag.appendChild(makeTransitionOptionRow("crossfade", "Crossfade", meta.t === "Crossfade", () => {
              send({ type: "setSongTransition", songIndex: idx, transitionType: "Crossfade" });
              closeTransitionPopover();
            }));
            frag.appendChild(makeTransitionDivider());
            frag.appendChild(makeTransitionSwitchRow("megaphone", "amber", "Cue Next Section", meta.isAutoTransitionAvailable, !!song.cueNextSongSection, (val) => {
              send({ type: "setSongCueNextSection", songIndex: idx, boolValue: val });
            }));
          }

          els.transitionPopover.replaceChildren(frag);
          if (keepDelayFocus) {
            const nextInput = els.transitionPopover.querySelector(".tp-delay-input");
            if (nextInput) {
              nextInput.focus();
              const len = nextInput.value.length;
              try { nextInput.setSelectionRange(len, len); } catch (_) {}
            }
          }
          if (openTransitionAnchorEl && openTransitionAnchorEl.isConnected) {
            positionTransitionPopover(openTransitionAnchorEl);
          }
        }

        function openTransitionPopover(songIndex, anchorEl) {
          if (openTransitionSongIndex === songIndex && !els.transitionPopover.classList.contains("hidden")) {
            closeTransitionPopover();
            return;
          }
          openTransitionSongIndex = songIndex;
          openTransitionAnchorEl = anchorEl;
          els.transitionPopoverBackdrop.classList.remove("hidden");
          els.transitionPopover.classList.remove("hidden");
          renderTransitionPopoverContent();
          positionTransitionPopover(anchorEl);
        }

        function renderSetlist(songs) {
          const sig = songs.map((s) => [
            s.id,
            s.title,
            s.musicalKey,
            s.bpm,
            s.timeSignature || "",
            s.isActive ? 1 : 0,
            s.transitionType || "",
            s.continuePad ? 1 : 0,
            s.continueClick ? 1 : 0,
            s.continuePadKeySource || "",
            s.autoLinkClickTempoSource || "",
            s.autoLinkDelaySeconds || 0,
            s.autoLinkDelayMeasures || 2,
            s.cueNextSongSection ? 1 : 0,
            s.excludesClickAndGuide ? 1 : 0
          ].join(":")).join("|");
          if (sig === lastSetlistSig) return;
          lastSetlistSig = sig;

          const deskFrag = document.createDocumentFragment();
          const mobFrag = document.createDocumentFragment();

          songs.forEach((s, idx) => {
            const isLastSong = idx >= songs.length - 1;
            const meta = computeTransitionMeta(s, isLastSong);
            const grad = FALLBACK_GRADIENTS[idx % FALLBACK_GRADIENTS.length];
            const wrap = document.createElement("div");
            wrap.className = "song-card-wrap";

            const card = document.createElement("button");
            card.type = "button";
            card.className = "song-card" + (s.isActive ? " active" : "");
            card.dataset.songId = s.id;
            card.title = (s.artist ? s.artist + " · " : "") + Math.round(s.bpm || 0) + " BPM" + (s.timeSignature ? " · " + s.timeSignature : "");
            card.addEventListener("click", () => send({ type: "selectSong", songIndex: s.index }));

            const art = document.createElement("div");
            art.className = "song-art";
            art.style.background = grad;
            const scrim = document.createElement("div");
            scrim.className = "song-art-scrim";
            const artLabel = document.createElement("div");
            artLabel.className = "song-art-label";
            artLabel.textContent = s.title || "Untitled";
            art.appendChild(scrim);
            art.appendChild(artLabel);

            const line = document.createElement("div");
            line.className = "song-card-line";
            line.appendChild(makeSmallPlayOutline());
            const titleEl = document.createElement("span");
            titleEl.className = "song-card-title";
            titleEl.textContent = s.title || "Untitled";
            line.appendChild(titleEl);
            const keyStr = cleanKeyLabel(s.musicalKey);
            if (keyStr) {
              const keyEl = document.createElement("span");
              keyEl.className = "song-card-key";
              keyEl.textContent = "(" + keyStr + ")";
              line.appendChild(keyEl);
            }

            card.appendChild(art);
            card.appendChild(line);
            wrap.appendChild(card);

            const badge = document.createElement("button");
            badge.type = "button";
            badge.className = "transition-badge-btn" + (meta.stateClass ? (" " + meta.stateClass) : "");
            badge.title = isLastSong ? "Setlist End Transition" : "Transition to Next Song";
            badge.setAttribute("aria-label", isLastSong ? "Setlist End Transition" : ("Transition after " + (s.title || "song")));
            badge.dataset.songIndex = String(s.index);
            const gradId = (meta.isContinuePad && meta.isContinueClick) ? ("pbTransGradD_" + idx) : null;
            badge.appendChild(makeTransitionIconSvg(meta.iconKind, gradId));
            if (meta.delayBadgeText) {
              const pill = document.createElement("span");
              pill.className = "transition-delay-pill" + (meta.isContinueClick ? " is-click" : "");
              pill.textContent = meta.delayBadgeText;
              badge.appendChild(pill);
            }
            badge.addEventListener("click", (ev) => {
              ev.stopPropagation();
              openTransitionPopover(s.index, badge);
            });
            wrap.appendChild(badge);
            deskFrag.appendChild(wrap);

            const mobWrap = document.createElement("div");
            mobWrap.className = "mob-song-row-wrap";

            const row = document.createElement("button");
            row.type = "button";
            row.className = "mob-song-row" + (s.isActive ? " active" : "");
            row.dataset.songId = s.id;
            row.addEventListener("click", () => send({ type: "selectSong", songIndex: s.index }));

            const thumb = document.createElement("div");
            thumb.className = "mob-song-thumb";
            thumb.style.background = grad;

            const info = document.createElement("div");
            info.className = "mob-song-info";
            const rName = document.createElement("div");
            rName.className = "mob-song-name";
            rName.textContent = s.title || "Untitled";
            const rSub = document.createElement("div");
            rSub.className = "mob-song-sub";
            rSub.textContent = (keyStr || "--") + " · " + Math.round(s.bpm || 0) + " BPM" + (s.timeSignature ? " · " + s.timeSignature : "");
            info.appendChild(rName);
            info.appendChild(rSub);
            row.appendChild(thumb);
            row.appendChild(info);

            const mobBadge = document.createElement("button");
            mobBadge.type = "button";
            mobBadge.className = "mob-transition-badge-btn" + (meta.stateClass ? (" " + meta.stateClass) : "");
            mobBadge.title = isLastSong ? "Setlist End Transition" : "Transition to Next Song";
            mobBadge.setAttribute("aria-label", isLastSong ? "Setlist End Transition" : ("Transition after " + (s.title || "song")));
            mobBadge.dataset.songIndex = String(s.index);
            const mobGradId = (meta.isContinuePad && meta.isContinueClick) ? ("pbTransGradM_" + idx) : null;
            mobBadge.appendChild(makeTransitionIconSvg(meta.iconKind, mobGradId));
            if (meta.delayBadgeText) {
              const pill = document.createElement("span");
              pill.className = "transition-delay-pill" + (meta.isContinueClick ? " is-click" : "");
              pill.textContent = meta.delayBadgeText;
              mobBadge.appendChild(pill);
            }
            mobBadge.addEventListener("click", (ev) => {
              ev.stopPropagation();
              openTransitionPopover(s.index, mobBadge);
            });

            mobWrap.appendChild(row);
            mobWrap.appendChild(mobBadge);
            mobFrag.appendChild(mobWrap);
          });

          // Empty matte placeholder slots up to 6 for balanced wide-screen row
          for (let p = songs.length; p < 6; p++) {
            const ph = document.createElement("div");
            ph.className = "song-card placeholder";
            const box = document.createElement("div");
            box.className = "song-card-placeholder-box";
            ph.appendChild(box);
            deskFrag.appendChild(ph);
          }

          els.setlistCarousel.replaceChildren(deskFrag);
          els.mobileSetlistList.replaceChildren(mobFrag);
          if (openTransitionSongIndex !== null) {
            const selector = (window.innerWidth < 900) ? ".mob-transition-badge-btn" : ".transition-badge-btn";
            const match = document.querySelector(selector + "[data-song-index='" + openTransitionSongIndex + "']");
            if (match) openTransitionAnchorEl = match;
          }
          applyArtworkToCards();
        }

        function renderTracks(tracks, anySolo) {
          const sig = tracks.map((t) => t.id + ":" + t.name + ":" + t.role).join("|");
          if (sig !== lastTrackSig) {
            lastTrackSig = sig;
            trackEls.clear();
            const frag = document.createDocumentFragment();
            for (const t of tracks) {
              const strip = document.createElement("div");
              strip.className = "strip";

              const soloBtn = document.createElement("button");
              soloBtn.type = "button";
              soloBtn.className = "solo-circle";
              soloBtn.textContent = "S";
              soloBtn.addEventListener("click", () => send({ type: "toggleSolo", trackId: t.id }));

              const pan = createPanBar({
                id: "tpan_" + t.id,
                onChange: (p) => send({ type: "setTrackPan", trackId: t.id, pan: p }),
                onCommit: () => send({ type: "commitTrackMix" })
              });

              const isClick = String(t.role || "").toLowerCase().includes("click") || String(t.name || "").toLowerCase() === "click";
              const fader = createVerticalFader({
                id: "tvol_" + t.id,
                isClick,
                getDefault: () => (state ? state.defaultFaderLevel : 0.8),
                onChange: (v) => send({ type: "setTrackVolume", trackId: t.id, volume: v }),
                onCommit: () => send({ type: "commitTrackMix" })
              });

              const nameBtn = document.createElement("button");
              nameBtn.type = "button";
              nameBtn.className = "strip-name-btn";
              nameBtn.textContent = t.shortName || t.name;
              nameBtn.title = t.name;
              nameBtn.addEventListener("click", () => send({ type: "toggleMute", trackId: t.id }));

              strip.appendChild(soloBtn);
              strip.appendChild(pan.el);
              strip.appendChild(fader.el);
              strip.appendChild(nameBtn);
              frag.appendChild(strip);
              trackEls.set(t.id, { strip, soloBtn, pan, fader, nameBtn });
            }
            els.tracksScroller.replaceChildren(frag);
          }

          for (const t of tracks) {
            const entry = trackEls.get(t.id);
            if (!entry) continue;
            entry.strip.classList.toggle("muted", !!t.isMuted);
            entry.strip.classList.toggle("dimmed", Boolean(anySolo && !t.isSoloed && !t.isSoloSafe));
            entry.soloBtn.className = "solo-circle" + (t.isSoloed ? " soloed" : (t.isSoloSafe ? " solo-safe" : ""));
            if (!activeDrags.has("tvol_" + t.id)) entry.fader.setValue(t.volume);
            if (!activeDrags.has("tpan_" + t.id)) entry.pan.setPan(t.pan);
            entry.nameBtn.textContent = t.shortName || t.name;
          }
        }

        function renderBuses(buses, anySolo) {
          const sig = buses.map((b) => b.id + ":" + b.name).join("|");
          if (sig !== lastBusSig) {
            lastBusSig = sig;
            busEls.clear();
            const frag = document.createDocumentFragment();
            for (const b of buses) {
              const strip = document.createElement("div");
              strip.className = "strip";

              const soloBtn = document.createElement("button");
              soloBtn.type = "button";
              soloBtn.className = "solo-circle";
              soloBtn.textContent = "S";
              soloBtn.addEventListener("click", () => send({ type: "toggleBusSolo", busId: b.id }));

              const outPill = document.createElement("div");
              outPill.className = "out-pill";
              outPill.textContent = b.physicalOutputChannel || "1-2";

              const isClick = String(b.name || "").toLowerCase() === "click";
              const fader = createVerticalFader({
                id: "bvol_" + b.id,
                isClick,
                getDefault: () => (state ? state.defaultFaderLevel : 0.8),
                onChange: (v) => send({ type: "setBusVolume", busId: b.id, volume: v }),
                onCommit: (v) => send({ type: "commitBusMix", busId: b.id, volume: v })
              });

              const nameBtn = document.createElement("button");
              nameBtn.type = "button";
              nameBtn.className = "strip-name-btn";
              nameBtn.textContent = b.shortName || b.name;
              nameBtn.title = b.name;
              nameBtn.addEventListener("click", () => send({ type: "toggleBusMute", busId: b.id }));

              strip.appendChild(soloBtn);
              strip.appendChild(outPill);
              strip.appendChild(fader.el);
              strip.appendChild(nameBtn);
              frag.appendChild(strip);
              busEls.set(b.id, { strip, soloBtn, outPill, fader, nameBtn });
            }
            els.busesScroller.replaceChildren(frag);
          }

          for (const b of buses) {
            const entry = busEls.get(b.id);
            if (!entry) continue;
            entry.strip.classList.toggle("muted", !!b.isMuted);
            entry.strip.classList.toggle("dimmed", Boolean(anySolo && !b.isSoloed && !b.isSoloSafe));
            entry.soloBtn.className = "solo-circle" + (b.isSoloed ? " soloed" : (b.isSoloSafe ? " solo-safe" : ""));
            entry.outPill.textContent = b.physicalOutputChannel || "1-2";
            if (!activeDrags.has("bvol_" + b.id)) entry.fader.setValue(b.volume);
            entry.nameBtn.textContent = b.shortName || b.name;
          }
        }

        function renderPad(pad, anySolo) {
          if (!pad) return;
          els.padFireBtn.classList.toggle("active", !!pad.isActive);
          els.mobPadFireBtn.classList.toggle("active-emerald", !!pad.isActive);
          els.padLinkBtn.classList.toggle("active", !!pad.isLinked);
          els.mobPadLinkBtn.classList.toggle("active", !!pad.isLinked);

          const packs = Array.isArray(pad.packs) ? pad.packs : [];
          const packSig = packs.map((p) => p.id + ":" + p.name).join("|");
          if (packSig !== lastPackSig) {
            lastPackSig = packSig;
            for (const sel of [els.padPackSelect, els.mobPadPackSelect]) {
              sel.replaceChildren();
              for (const p of packs) {
                const opt = document.createElement("option");
                opt.value = p.id;
                opt.textContent = p.name;
                sel.appendChild(opt);
              }
            }
          }
          if (pad.activePackId) {
            els.padPackSelect.value = pad.activePackId;
            els.mobPadPackSelect.value = pad.activePackId;
          }

          const currentNorm = normKey(pad.currentKey);
          const lockedNorm = pad.lockedKey ? normKey(pad.lockedKey) : null;
          for (const grid of [els.padKeyGrid, els.mobPadKeyGrid]) {
            for (const btn of grid.querySelectorAll(".pad-key")) {
              const k = btn.dataset.key;
              btn.classList.toggle("active", Boolean(pad.isActive && currentNorm === k));
              btn.disabled = Boolean(lockedNorm && lockedNorm !== k);
            }
          }

          if (padStripRefs) {
            padStripRefs.strip.classList.toggle("muted", !!pad.isMuted);
            padStripRefs.strip.classList.toggle("dimmed", Boolean(anySolo && !pad.isSoloed));
            padStripRefs.soloBtn.className = "solo-circle" + (pad.isSoloed ? " soloed" : "");
            if (!activeDrags.has("padVol")) padStripRefs.fader.setValue(pad.volume);
            if (!activeDrags.has("padPan")) padStripRefs.pan.setPan(pad.pan);
          }
          if (mobPadFader && !activeDrags.has("mobPadVol")) {
            mobPadFader.setValue(pad.volume);
          }
          els.mobPadMuteBtn.classList.toggle("muted", !!pad.isMuted);
          els.mobPadSoloBtn.classList.toggle("soloed", !!pad.isSoloed);
        }

        function renderMobileSections(sections) {
          const sig = sections.map((s) => s.id + ":" + s.name + ":" + (s.isActive ? 1 : 0) + ":" + (s.isQueued ? 1 : 0) + ":" + (s.colorHex || "")).join("|");
          if (sig === lastSectionSig) return;
          lastSectionSig = sig;
          const frag = document.createDocumentFragment();
          sections.forEach((sec, idx) => {
            const btn = document.createElement("button");
            btn.type = "button";
            btn.className = "mob-sec-btn" + (sec.isActive ? " active" : "") + (sec.isQueued ? " queued" : "");
            btn.addEventListener("click", () => send({ type: "jumpSection", sectionIndex: idx }));
            const swatch = document.createElement("span");
            swatch.className = "mob-sec-swatch";
            swatch.style.background = sec.colorHex || "#40BFEF";
            const label = document.createElement("span");
            label.textContent = sec.name || "Section";
            btn.appendChild(swatch);
            btn.appendChild(label);
            frag.appendChild(btn);
          });
          els.mobileSectionsGrid.replaceChildren(frag);
        }

        function renderState() {
          if (!state) return;
          els.setlistTitleText.textContent = state.setlistName || "New Setlist";
          const tsNum = Math.max(1, state.timeSignatureNumerator || 4);
          const tsDen = Math.max(1, state.timeSignatureDenominator || 4);
          const keyLabel = state.musicalKey || "--";
          els.bpmReadout.textContent = state.bpm > 0 ? String(Math.round(state.bpm)) : "--";
          els.tsReadout.textContent = tsNum + "/" + tsDen;
          els.mobSongTitle.textContent = state.songTitle || "No Song";
          els.mobMetaReadout.textContent = Math.round(state.bpm || 0) + " · " + tsNum + "/" + tsDen + " · " + keyLabel;

          const isStopClick = Boolean(state.isPostSongClickActive && !state.isPlaying);
          els.rtzBtn.classList.toggle("stop-click", isStopClick);
          setSvgChildren(els.rtzBtn, isStopClick ? makeStopIcon("#40BFEF") : makeRTZIcon("#C5CAD3"));
          els.mobRtzBtn.classList.toggle("active-cyan", isStopClick);
          setSvgChildren(els.mobRtzBtn, isStopClick ? makeStopIcon("#40BFEF") : makeRTZIcon("#C5CAD3"));

          els.playBtn.classList.toggle("play-active", !!state.isPlaying);
          setSvgChildren(els.playBtn, makePlayIcon("#40E073", !!state.isPlaying));
          els.mobPlayBtn.classList.toggle("active-emerald", !!state.isPlaying);
          setSvgChildren(els.mobPlayBtn, makePlayIcon("#40E073", !!state.isPlaying));

          els.fadeBtn.classList.toggle("fade-out", !!state.isFadedOut);
          setSvgChildren(els.fadeBtn, makeFadeIcon(state.isFadedOut ? "#8E95A0" : "#C5CAD3"));
          els.mobFadeBtn.classList.toggle("fade-out", !!state.isFadedOut);
          setSvgChildren(els.mobFadeBtn, makeFadeIcon(state.isFadedOut ? "#8E95A0" : "#C5CAD3"));

          const anySolo = Boolean(state.hasAnySolo);
          els.clearSolosBtn.classList.toggle("hidden", !anySolo);
          els.mobUtilityRow.classList.toggle("hidden", !anySolo);
          els.muteMidiBtn.classList.toggle("active-red", !!state.isMIDIMuted);
          els.mobMuteMidiBtn.classList.toggle("active-red", !!state.isMIDIMuted);

          const singleOn = state.isLoopActive && state.loopMode === "single";
          const infOn = state.isLoopActive && state.loopMode === "infinite";
          els.loop1xBtn.classList.toggle("active", !!singleOn);
          els.mobLoop1xBtn.classList.toggle("active-white", !!singleOn);
          els.loopInfBtn.classList.toggle("active", !!infOn);
          els.mobLoopInfBtn.classList.toggle("active-white", !!infOn);

          if (masterRefs && !activeDrags.has("masterVol")) {
            masterRefs.fader.setValue(state.masterVolume);
          }

          renderSetlist(Array.isArray(state.setlist) ? state.setlist : []);
          if (openTransitionSongIndex !== null) {
            renderTransitionPopoverContent();
          }
          if (hoveredLaneMarker !== null && !laneMarkerExistsInState(hoveredLaneMarker)) {
            hideLaneMarkerTooltip(false);
          }
          renderTracks(Array.isArray(state.tracks) ? state.tracks : [], anySolo);
          renderBuses(Array.isArray(state.buses) ? state.buses : [], anySolo);
          renderPad(state.pad, anySolo);
          renderMobileSections(Array.isArray(state.sections) ? state.sections : []);
          renderProgressSections();
          updatePlayheadUI();
          drawWaveform();
        }

        function setMaskLevel(maskEl, level) {
          if (!maskEl) return;
          const v = Math.max(0, Math.min(1, (level || 0) / 100));
          maskEl.style.transform = "scaleY(" + (1 - v) + ")";
        }

        function applyMeters(pkt) {
          if (masterRefs && Array.isArray(pkt.master)) {
            setMaskLevel(masterRefs.fader.vuMaskL, pkt.master[0]);
            setMaskLevel(masterRefs.fader.vuMaskR, pkt.master[1]);
          }
          if (padStripRefs && Array.isArray(pkt.pad)) {
            setMaskLevel(padStripRefs.fader.vuMaskL, pkt.pad[0]);
            setMaskLevel(padStripRefs.fader.vuMaskR, pkt.pad[1]);
          }
          const tMap = pkt.tracks || {};
          for (const [id, entry] of trackEls.entries()) {
            const pair = tMap[id];
            setMaskLevel(entry.fader.vuMaskL, pair ? pair[0] : 0);
            setMaskLevel(entry.fader.vuMaskR, pair ? pair[1] : 0);
          }
          const bMap = pkt.buses || {};
          for (const [id, entry] of busEls.entries()) {
            const pair = bMap[id];
            setMaskLevel(entry.fader.vuMaskL, pair ? pair[0] : 0);
            setMaskLevel(entry.fader.vuMaskR, pair ? pair[1] : 0);
          }
        }

        function waveformGeometry(w) {
          const duration = Math.max(0.1, (state && state.duration > 0 ? state.duration : waveform.duration) || 1);
          const bpm = (state && state.bpm > 20) ? state.bpm : 120;
          const num = Math.max(1, (state && state.timeSignatureNumerator) || 4);
          const den = Math.max(1, (state && state.timeSignatureDenominator) || 4);
          const secPerBeat = (60.0 / bpm) * (4.0 / den);
          const secPerMeasure = Math.max(0.25, secPerBeat * num);
          const isFull = timelineMode === "waveform-full";
          const pos = currentInterpolatedTransport();

          if (isFull) {
            return {
              isFull: true,
              duration,
              secPerBeat,
              secPerMeasure,
              num,
              playheadX: Math.max(0, Math.min(w, (pos.time / duration) * w)),
              pxPerSec: w / duration,
              scrollX: 0,
              pos
            };
          }

          const playheadX = 36;
          const pxPerMeasure = (window.innerWidth < 900) ? 46 : 62;
          const pxPerSec = pxPerMeasure / secPerMeasure;
          const minOffset = -(duration - pos.time) * pxPerSec;
          const maxOffset = pos.time * pxPerSec;
          userScrollOffset = Math.max(minOffset, Math.min(maxOffset, userScrollOffset));
          const scrollX = playheadX - pos.time * pxPerSec + userScrollOffset;
          return {
            isFull: false,
            duration,
            secPerBeat,
            secPerMeasure,
            num,
            playheadX,
            pxPerSec,
            scrollX,
            pos
          };
        }

        function roundRectPath(ctx, x, y, w, h, r) {
          const rr = Math.max(0, Math.min(r, w / 2, h / 2));
          ctx.beginPath();
          ctx.moveTo(x + rr, y);
          ctx.lineTo(x + w - rr, y);
          ctx.quadraticCurveTo(x + w, y, x + w, y + rr);
          ctx.lineTo(x + w, y + h - rr);
          ctx.quadraticCurveTo(x + w, y + h, x + w - rr, y + h);
          ctx.lineTo(x + rr, y + h);
          ctx.quadraticCurveTo(x, y + h, x, y + h - rr);
          ctx.lineTo(x, y + rr);
          ctx.quadraticCurveTo(x, y, x + rr, y);
          ctx.closePath();
        }

        function drawMiniRepeatGlyph(ctx, cx, cy, size, color) {
          const hs = size * 0.45;
          ctx.save();
          ctx.strokeStyle = color;
          ctx.lineWidth = 1.2;
          ctx.lineCap = "round";
          ctx.lineJoin = "round";
          ctx.beginPath();
          ctx.moveTo(cx - hs, cy - hs * 0.2);
          ctx.lineTo(cx - hs, cy - hs * 0.65);
          ctx.lineTo(cx + hs, cy - hs * 0.65);
          ctx.moveTo(cx + hs * 0.55, cy - hs * 1.05);
          ctx.lineTo(cx + hs, cy - hs * 0.65);
          ctx.lineTo(cx + hs * 0.55, cy - hs * 0.25);

          ctx.moveTo(cx + hs, cy + hs * 0.2);
          ctx.lineTo(cx + hs, cy + hs * 0.65);
          ctx.lineTo(cx - hs, cy + hs * 0.65);
          ctx.moveTo(cx - hs * 0.55, cy + hs * 0.25);
          ctx.lineTo(cx - hs, cy + hs * 0.65);
          ctx.lineTo(cx - hs * 0.55, cy + hs * 1.05);
          ctx.stroke();
          ctx.restore();
        }

        function drawWaveform() {
          if (timelineMode !== "waveform" && timelineMode !== "waveform-full") return;
          const canvas = els.waveformCanvas;
          const rect = canvas.getBoundingClientRect();
          if (rect.width < 2 || rect.height < 2) return;
          const dpr = Math.min(window.devicePixelRatio || 1, 2);
          const cw = Math.round(rect.width * dpr);
          const ch = Math.round(rect.height * dpr);
          if (canvas.width !== cw || canvas.height !== ch) {
            canvas.width = cw;
            canvas.height = ch;
          }
          const ctx = canvas.getContext("2d");
          ctx.setTransform(dpr, 0, 0, dpr, 0, 0);

          const w = rect.width;
          const h = rect.height;
          const isMob = window.innerWidth < 900;
          const boxTop = 2;
          const bottomPad = isMob ? 18 : 24;
          const boxBottom = Math.max(boxTop + 30, h - bottomPad);
          const boxH = boxBottom - boxTop;
          const midY = boxTop + boxH * 0.50;
          const maxAmp = boxH * 0.30;

          ctx.fillStyle = "#0D0F12";
          ctx.fillRect(0, 0, w, h);

          const g = waveformGeometry(w);
          const sections = (state && Array.isArray(state.sections)) ? state.sections : [];
          const loopedId = state ? state.loopedSectionId : null;

          // 1. Bordered rounded section boxes
          for (const sec of sections) {
            const rawX1 = g.scrollX + sec.startTime * g.pxPerSec;
            const rawX2 = g.scrollX + sec.endTime * g.pxPerSec;
            if (rawX2 < -10 || rawX1 > w + 10) continue;

            const bx = rawX1 + 2;
            const bw = Math.max(2, (rawX2 - rawX1) - 4);
            const col = sec.colorHex || "#40BFEF";
            const isLooped = Boolean(state && state.isLoopActive && ((loopedId && sec.id === loopedId) || (!loopedId && sec.isActive)));
            const isQueued = Boolean(sec.isQueued);

            roundRectPath(ctx, bx, boxTop, bw, boxH, 6);
            if (isQueued) {
              ctx.fillStyle = "rgba(30, 153, 230, 0.28)";
            } else if (isLooped) {
              ctx.fillStyle = hexToRgba(col, 0.28);
            } else {
              ctx.fillStyle = hexToRgba(col, 0.12);
            }
            ctx.fill();

            if (isQueued) {
              ctx.strokeStyle = "#40D9FF";
              ctx.lineWidth = 2;
            } else if (isLooped) {
              ctx.strokeStyle = "#FACC15";
              ctx.lineWidth = 2;
            } else {
              ctx.strokeStyle = hexToRgba(col, 0.65);
              ctx.lineWidth = 1;
            }
            ctx.stroke();

            // Measure lines & beat subdivisions clipped inside section box
            ctx.save();
            roundRectPath(ctx, bx, boxTop, bw, boxH, 6);
            ctx.clip();
            const pxPerBeat = g.secPerBeat * g.pxPerSec;
            const firstBarIndex = Math.max(0, Math.floor((sec.startTime) / g.secPerMeasure));
            const lastBarIndex = Math.ceil(sec.endTime / g.secPerMeasure);
            for (let barIdx = firstBarIndex; barIdx <= lastBarIndex; barIdx++) {
              const barTime = barIdx * g.secPerMeasure;
              const mx = g.scrollX + barTime * g.pxPerSec;
              if (barTime >= sec.startTime - 0.05 && barTime < sec.endTime - 0.05) {
                ctx.fillStyle = "rgba(255, 255, 255, 0.18)";
                ctx.fillRect(mx, boxTop, 1, boxH);
                if (g.secPerMeasure * g.pxPerSec >= 24) {
                  ctx.fillStyle = "rgba(255, 255, 255, 0.85)";
                  ctx.font = "600 9.5px -apple-system, BlinkMacSystemFont, sans-serif";
                  ctx.fillText(String(barIdx + 1), mx + 4, boxBottom - 6);
                }
              }
              if (pxPerBeat >= 10) {
                for (let b = 1; b < g.num; b++) {
                  const bt = barTime + b * g.secPerBeat;
                  if (bt > sec.startTime + 0.05 && bt < sec.endTime - 0.05) {
                    const bxx = g.scrollX + bt * g.pxPerSec;
                    ctx.fillStyle = "rgba(255, 255, 255, 0.055)";
                    ctx.fillRect(bxx, boxTop, 1, boxH);
                  }
                }
              }
            }
            ctx.restore();

            // Circular abbreviated badge (top-left)
            if (bw >= 26) {
              const badgeR = isMob ? 9 : 11;
              const cx = bx + badgeR + 5;
              const cy = boxTop + badgeR + 5;
              ctx.beginPath();
              ctx.arc(cx, cy, badgeR, 0, Math.PI * 2);
              ctx.fillStyle = isQueued ? "#40D9FF" : "#14171C";
              ctx.fill();
              ctx.strokeStyle = isQueued ? "#40D9FF" : col;
              ctx.lineWidth = isQueued ? 2 : 1.5;
              ctx.stroke();

              const abbr = (sec.abbreviation && sec.abbreviation.trim().length > 0)
                ? sec.abbreviation.trim()
                : abbreviateSection(sec.name);
              ctx.fillStyle = isQueued ? "#0E1012" : "#FFFFFF";
              ctx.font = "700 " + (isMob ? "8px" : "9px") + " -apple-system, BlinkMacSystemFont, sans-serif";
              ctx.textAlign = "center";
              ctx.textBaseline = "middle";
              ctx.fillText(abbr.slice(0, 3), cx, cy + 0.5);
              ctx.textAlign = "start";
              ctx.textBaseline = "alphabetic";

              if (isQueued && bw >= 68) {
                const pillX = cx + badgeR + 5;
                const pillY = cy - 7;
                roundRectPath(ctx, pillX, pillY, 30, 14, 3);
                ctx.fillStyle = "#40D9FF";
                ctx.fill();
                ctx.fillStyle = "#0E1012";
                ctx.font = "800 8.5px -apple-system, BlinkMacSystemFont, sans-serif";
                ctx.textAlign = "center";
                ctx.textBaseline = "middle";
                ctx.fillText("NEXT", pillX + 15, cy + 0.5);
                ctx.textAlign = "start";
                ctx.textBaseline = "alphabetic";
              }
            }

            // Subtle loop icon box (top-right)
            if (bw >= 56 && !isMob) {
              const lx = bx + bw - 25;
              const ly = boxTop + 5;
              roundRectPath(ctx, lx, ly, 20, 20, 4);
              ctx.fillStyle = isLooped ? "rgba(250, 204, 21, 0.18)" : "rgba(14, 16, 19, 0.72)";
              ctx.fill();
              ctx.strokeStyle = isLooped ? "#FACC15" : "rgba(255, 255, 255, 0.14)";
              ctx.lineWidth = 1;
              ctx.stroke();
              drawMiniRepeatGlyph(ctx, lx + 10, ly + 10, 11, isLooped ? "#FACC15" : "rgba(255,255,255,0.45)");
            }
          }

          // 2. Smooth continuous mirrored filled polygon silhouette
          const peaks = waveform.peaks;
          if (peaks.length > 0) {
            const count = peaks.length;
            const visibleStartSec = Math.max(0, (0 - g.scrollX) / g.pxPerSec);
            const visibleEndSec = Math.min(g.duration, (w - g.scrollX) / g.pxPerSec);
            const iStart = Math.max(0, Math.floor((visibleStartSec / g.duration) * count) - 1);
            const iEnd = Math.min(count - 1, Math.ceil((visibleEndSec / g.duration) * count) + 1);

            if (iEnd >= iStart) {
              const step = Math.max(1, Math.floor((iEnd - iStart) / Math.max(200, Math.ceil(w * 2))));
              const pts = [];
              for (let i = iStart; i <= iEnd; i += step) {
                const t = (i / Math.max(1, count - 1)) * g.duration;
                const x = g.scrollX + t * g.pxPerSec;
                const amp = Math.max(0, Math.min(1, peaks[i] / 100)) * maxAmp;
                pts.push({ x, amp });
              }
              if (pts.length > 0) {
                const grad = ctx.createLinearGradient(0, midY - maxAmp, 0, midY + maxAmp);
                grad.addColorStop(0.0, "rgba(220, 227, 236, 0.90)");
                grad.addColorStop(0.5, "rgba(157, 176, 194, 0.88)");
                grad.addColorStop(1.0, "rgba(220, 227, 236, 0.90)");

                ctx.beginPath();
                ctx.moveTo(pts[0].x, midY);
                for (let k = 0; k < pts.length; k++) {
                  ctx.lineTo(pts[k].x, midY - pts[k].amp);
                }
                for (let k = pts.length - 1; k >= 0; k--) {
                  ctx.lineTo(pts[k].x, midY + pts[k].amp);
                }
                ctx.closePath();
                ctx.fillStyle = grad;
                ctx.fill();
              }
            }
          }

          // Subtle center line clamped to song bounds
          const axisStartX = Math.max(0, g.scrollX + 2);
          const axisEndX = Math.min(w, g.scrollX + g.duration * g.pxPerSec - 2);
          if (axisEndX > axisStartX) {
            ctx.fillStyle = "rgba(255, 255, 255, 0.32)";
            ctx.fillRect(axisStartX, midY - 0.5, axisEndX - axisStartX, 1);
          }

          // Two-row cue lane matching WaveformTimelineView (Upper: Automation / Directional / SMPTE; Lower: enabled-bus MIDI cues)
          const upperRowY = boxBottom + (isMob ? 5.5 : 7.0);
          const lowerRowY = boxBottom + (isMob ? 13.0 : 17.5);
          const hoverKey = hoveredLaneMarker ? hoveredLaneMarker.key : null;

          // Automation points (emerald circles + optional transition duration bar)
          const automationPoints = (state && Array.isArray(state.automationPoints)) ? state.automationPoints : [];
          for (const pt of automationPoints) {
            const cx = g.scrollX + pt.time * g.pxPerSec;
            const durPx = pt.durationSeconds > 0 ? (pt.durationSeconds * g.pxPerSec) : 0;
            const endX = cx + durPx;
            if (endX < -12 || cx > w + 12) continue;
            if (durPx > 0) {
              roundRectPath(ctx, cx, upperRowY - 1.25, durPx, 2.5, 1.25);
              ctx.fillStyle = "rgba(64, 224, 115, 0.92)";
              ctx.fill();
            }
            if (cx >= -10 && cx <= w + 10) {
              ctx.beginPath();
              ctx.arc(cx, upperRowY, 3.5, 0, Math.PI * 2);
              ctx.fillStyle = "#40E073";
              ctx.fill();
              if (hoverKey === ("auto:" + pt.id)) {
                ctx.strokeStyle = "rgba(255, 255, 255, 0.92)";
                ctx.lineWidth = 1.3;
                ctx.stroke();
              }
            }
          }

          // Directional cues (cyan diamonds)
          const directionalCues = (state && Array.isArray(state.directionalCues)) ? state.directionalCues : [];
          for (const cue of directionalCues) {
            const cx = g.scrollX + cue.time * g.pxPerSec;
            if (cx < -10 || cx > w + 10) continue;
            ctx.beginPath();
            ctx.moveTo(cx, upperRowY - 4.5);
            ctx.lineTo(cx + 4.5, upperRowY);
            ctx.lineTo(cx, upperRowY + 4.5);
            ctx.lineTo(cx - 4.5, upperRowY);
            ctx.closePath();
            ctx.fillStyle = "#00D9FA";
            ctx.fill();
            if (hoverKey === ("dir:" + cue.id)) {
              ctx.strokeStyle = "rgba(255, 255, 255, 0.92)";
              ctx.lineWidth = 1.3;
              ctx.stroke();
            }
          }

          // SMPTE cue (emerald diamond when SMPTE is enabled)
          const smpteCue = (state && state.smpteCue) ? state.smpteCue : null;
          if (smpteCue) {
            const cx = g.scrollX + smpteCue.time * g.pxPerSec;
            if (cx >= -10 && cx <= w + 10) {
              ctx.beginPath();
              ctx.moveTo(cx, upperRowY - 4.8);
              ctx.lineTo(cx + 4.8, upperRowY);
              ctx.lineTo(cx, upperRowY + 4.8);
              ctx.lineTo(cx - 4.8, upperRowY);
              ctx.closePath();
              ctx.fillStyle = "#40E073";
              ctx.fill();
              if (hoverKey === ("smpte:" + smpteCue.id)) {
                ctx.strokeStyle = "rgba(255, 255, 255, 0.92)";
                ctx.lineWidth = 1.3;
                ctx.stroke();
              }
            }
          }

          // Enabled-bus MIDI Cues (upward-pointing 10x7 triangles in lower row; never dimmed by MUTE MIDI)
          const midiCues = (state && Array.isArray(state.midiCues)) ? state.midiCues : [];
          for (const cue of midiCues) {
            const cx = g.scrollX + cue.time * g.pxPerSec;
            if (cx < -10 || cx > w + 10) continue;
            ctx.beginPath();
            ctx.moveTo(cx, lowerRowY - 3.5);
            ctx.lineTo(cx - 5, lowerRowY + 3.5);
            ctx.lineTo(cx + 5, lowerRowY + 3.5);
            ctx.closePath();
            ctx.fillStyle = cue.colorHex || "#F7941D";
            ctx.fill();
            if (hoverKey === ("midi:" + cue.id)) {
              ctx.strokeStyle = "rgba(255, 255, 255, 0.92)";
              ctx.lineWidth = 1.2;
              ctx.stroke();
            }
          }

          // 3. Playhead (1.8px white line + 4x10px vertical rounded pill cap)
          const drawPlayheadX = g.playheadX;
          if (drawPlayheadX >= -6 && drawPlayheadX <= w + 6) {
            ctx.fillStyle = "#FFFFFF";
            ctx.fillRect(drawPlayheadX - 0.9, 0, 1.8, h);
            roundRectPath(ctx, drawPlayheadX - 2, 0, 4, 10, 2);
            ctx.fill();
          }
        }

        function renderProgressSections() {
          if (!state || !els.progressBarTrack || !els.progressBarSections) return;
          const sections = Array.isArray(state.sections) ? state.sections : [];
          const dur = Math.max(0.01, state.duration || 0.01);
          const trackW = els.progressBarTrack.getBoundingClientRect().width || 400;
          const loopedId = state.loopedSectionId || null;
          const nodes = [];
          for (const sec of sections) {
            const start = Math.max(0, Math.min(dur, sec.startTime || 0));
            const end = Math.max(start, Math.min(dur, sec.endTime || dur));
            const leftPct = (start / dur) * 100;
            const widthPct = Math.max(0, ((end - start) / dur) * 100);
            if (widthPct <= 0.05) continue;
            const pxW = (widthPct / 100) * trackW;
            const col = sec.colorHex || "#40BFEF";
            const isLooped = Boolean(state.isLoopActive && ((loopedId && sec.id === loopedId) || (!loopedId && sec.isActive)));
            const isQueued = Boolean(sec.isQueued);
            const seg = document.createElement("div");
            seg.className = "progress-seg" + (sec.isActive ? " active" : "") + (isQueued ? " queued" : "") + (isLooped ? " looped" : "");
            seg.style.left = leftPct.toFixed(3) + "%";
            seg.style.width = widthPct.toFixed(3) + "%";
            seg.style.background = hexToRgba(col, isQueued ? 0.50 : (sec.isActive || isLooped ? 0.48 : 0.26));
            seg.title = sec.name || "";
            if (pxW >= 64) {
              seg.textContent = sec.name || "";
            } else if (pxW >= 22) {
              seg.textContent = (sec.abbreviation && sec.abbreviation.trim()) ? sec.abbreviation.trim() : (sec.name || "");
            }
            nodes.push(seg);
          }
          els.progressBarSections.replaceChildren(...nodes);
        }

        function updatePlayheadUI() {
          if (!state) return;
          const pos = currentInterpolatedTransport();
          const timeStr = formatTime(pos.time);
          const barStr = "Bar " + pos.bar + "." + pos.beat;
          const elapsedTotalStr = formatShortTime(pos.time) + " / " + formatShortTime(state.duration || 0);
          els.timeReadout.textContent = timeStr;
          els.barBeatReadout.textContent = showBarBeatSub ? barStr : elapsedTotalStr;
          els.mobTimeReadout.textContent = timeStr;
          els.mobBarBeatReadout.textContent = barStr;

          const dur = Math.max(0.1, state.duration || 1);
          const pct = Math.max(0, Math.min(100, (pos.time / dur) * 100));
          els.progressBarFill.style.width = pct + "%";
          if (els.progressPlayhead) els.progressPlayhead.style.left = pct + "%";
          els.progressTimeLabel.textContent = timeStr;
          els.progressDurationLabel.textContent = formatTime(state.duration || 0);
          const sections = Array.isArray(state.sections) ? state.sections : [];
          const activeSec = sections.find((s) => pos.time >= s.startTime && pos.time < s.endTime) || sections.find((s) => s.isActive);
          els.progressSectionLabel.textContent = activeSec ? activeSec.name : "";
        }

        function rafTick() {
          let needsRedraw = false;
          if (state && state.isPlaying) {
            updatePlayheadUI();
            if (timelineMode === "waveform" && !isDraggingWave && Math.abs(userScrollOffset) > 0.5) {
              const idleMs = performance.now() - lastWaveBrowseAt;
              const hasQueued = (state.sections || []).some((s) => s.isQueued);
              if (idleMs > 4000 && !hasQueued) {
                userScrollOffset *= 0.88;
                if (Math.abs(userScrollOffset) < 0.8) userScrollOffset = 0;
              }
            }
            needsRedraw = true;
          } else if (Math.abs(userScrollOffset) > 0.5 && isDraggingWave) {
            needsRedraw = true;
          }
          if (needsRedraw && (timelineMode === "waveform" || timelineMode === "waveform-full")) {
            drawWaveform();
          }
          requestAnimationFrame(rafTick);
        }
        requestAnimationFrame(rafTick);

        // Waveform scrolling (wheel) + horizontal drag / tap-to-seek (pointerup < 6px)
        els.waveformCanvas.addEventListener("wheel", (e) => {
          hideLaneMarkerTooltip(true);
          if (timelineMode !== "waveform" || !state) return;
          const delta = Math.abs(e.deltaX) > Math.abs(e.deltaY) ? e.deltaX : (e.shiftKey ? e.deltaY : 0);
          if (delta !== 0) {
            e.preventDefault();
            userScrollOffset -= delta;
            lastWaveBrowseAt = performance.now();
            drawWaveform();
            if (!state.isPlaying) {
              if (waveWheelSeekTimer) clearTimeout(waveWheelSeekTimer);
              waveWheelSeekTimer = setTimeout(() => {
                waveWheelSeekTimer = null;
                if (!state || state.isPlaying || timelineMode !== "waveform" || state.duration <= 0) return;
                const rect = els.waveformCanvas.getBoundingClientRect();
                const g = waveformGeometry(rect.width);
                const targetTime = Math.max(0, Math.min(g.duration, g.pos.time - userScrollOffset / g.pxPerSec));
                snapTime = targetTime;
                userScrollOffset = 0;
                updatePlayheadUI();
                drawWaveform();
                send({ type: "seek", time: targetTime });
              }, 180);
            }
          }
        }, { passive: false });

        els.waveformCanvas.addEventListener("pointerdown", (e) => {
          hideLaneMarkerTooltip(true);
          if (!state || state.duration <= 0) return;
          if (waveWheelSeekTimer) { clearTimeout(waveWheelSeekTimer); waveWheelSeekTimer = null; }
          isDraggingWave = true;
          waveDragStartX = e.clientX;
          waveDragStartOffset = userScrollOffset;
          waveDragMoved = false;
          try { els.waveformCanvas.setPointerCapture(e.pointerId); } catch (_) {}
        });

        els.waveformCanvas.addEventListener("pointermove", (e) => {
          if (isDraggingWave && timelineMode === "waveform") {
            const dx = e.clientX - waveDragStartX;
            if (Math.abs(dx) >= 6) {
              waveDragMoved = true;
            }
            if (waveDragMoved) {
              userScrollOffset = waveDragStartOffset + dx;
              lastWaveBrowseAt = performance.now();
              drawWaveform();
            }
            return;
          }
          if (isDraggingWave || (timelineMode !== "waveform" && timelineMode !== "waveform-full") || !state) {
            hideLaneMarkerTooltip(true);
            return;
          }
          const rect = els.waveformCanvas.getBoundingClientRect();
          const localX = e.clientX - rect.left;
          const localY = e.clientY - rect.top;
          const isMob = window.innerWidth < 900;
          const boxBottom = Math.max(32, rect.height - (isMob ? 18 : 24));
          if (localY < boxBottom - 4) {
            hideLaneMarkerTooltip(true);
            return;
          }
          const upperRowY = boxBottom + (isMob ? 5.5 : 7.0);
          const lowerRowY = boxBottom + (isMob ? 13.0 : 17.5);
          const g = waveformGeometry(rect.width);
          let best = null;

          const consider = (dist, anchorX, marker) => {
            if (!best || dist < best.dist) {
              best = { dist, anchorX, marker };
            }
          };

          const autoPts = Array.isArray(state.automationPoints) ? state.automationPoints : [];
          for (const pt of autoPts) {
            const cx = g.scrollX + pt.time * g.pxPerSec;
            const durPx = pt.durationSeconds > 0 ? (pt.durationSeconds * g.pxPerSec) : 0;
            const dx = Math.abs(cx - localX);
            const dy = Math.abs(upperRowY - localY);
            const onBar = durPx > 0 && dy <= 5 && localX >= cx && localX <= cx + durPx;
            if ((dx <= 10 && dy <= 8) || onBar) {
              const dist = onBar ? Math.min(Math.hypot(dx, dy), dy + 4) : Math.hypot(dx, dy);
              consider(dist, onBar ? localX : cx, {
                key: "auto:" + pt.id,
                kind: "auto",
                shape: "circle",
                color: "#40E073",
                title: "Automation · " + (pt.name || "Automation"),
                sub: pt.detail || "Instant",
                desc: pt.description || ""
              });
            }
          }

          const dirCues = Array.isArray(state.directionalCues) ? state.directionalCues : [];
          for (const cue of dirCues) {
            const cx = g.scrollX + cue.time * g.pxPerSec;
            const dx = Math.abs(cx - localX);
            const dy = Math.abs(upperRowY - localY);
            if (dx <= 10 && dy <= 8) {
              consider(Math.hypot(dx, dy), cx, {
                key: "dir:" + cue.id,
                kind: "dir",
                shape: "diamond",
                color: "#00D9FA",
                title: "Directional Cue · " + (cue.label || ""),
                sub: ""
              });
            }
          }

          if (state.smpteCue) {
            const smpte = state.smpteCue;
            const cx = g.scrollX + smpte.time * g.pxPerSec;
            const dx = Math.abs(cx - localX);
            const dy = Math.abs(upperRowY - localY);
            if (dx <= 10 && dy <= 8) {
              consider(Math.hypot(dx, dy), cx, {
                key: "smpte:" + smpte.id,
                kind: "smpte",
                shape: "diamond",
                color: "#40E073",
                title: "SMPTE Timecode",
                sub: "Start " + (smpte.timeStart || "00:00:00:00")
              });
            }
          }

          const midiCues = Array.isArray(state.midiCues) ? state.midiCues : [];
          for (const cue of midiCues) {
            const cx = g.scrollX + cue.time * g.pxPerSec;
            const dx = Math.abs(cx - localX);
            const dy = Math.abs(lowerRowY - localY);
            if (dx <= 10 && dy <= 8) {
              consider(Math.hypot(dx, dy), cx, {
                key: "midi:" + cue.id,
                kind: "midi",
                shape: "triangle",
                color: cue.colorHex || "#F7941D",
                title: cue.label || cue.bus || "MIDI Cue",
                sub: ""
              });
            }
          }

          if (best) {
            const changed = !hoveredLaneMarker || hoveredLaneMarker.key !== best.marker.key;
            hoveredLaneMarker = best.marker;
            showLaneMarkerTooltip(best.marker, rect.left + best.anchorX, rect.top + boxBottom);
            if (changed) drawWaveform();
          } else {
            hideLaneMarkerTooltip(true);
          }
        });

        els.waveformCanvas.addEventListener("pointerleave", () => {
          hideLaneMarkerTooltip(true);
        });

        function endWaveformPointer(e, cancelled) {
          if (!isDraggingWave) return;
          isDraggingWave = false;
          try { els.waveformCanvas.releasePointerCapture(e.pointerId); } catch (_) {}
          if (cancelled || !state || state.duration <= 0) return;

          const rect = els.waveformCanvas.getBoundingClientRect();
          const g = waveformGeometry(rect.width);

          if (waveDragMoved) {
            if (!state.isPlaying && timelineMode === "waveform") {
              if (waveWheelSeekTimer) { clearTimeout(waveWheelSeekTimer); waveWheelSeekTimer = null; }
              const targetTime = Math.max(0, Math.min(g.duration, g.pos.time - userScrollOffset / g.pxPerSec));
              snapTime = targetTime;
              userScrollOffset = 0;
              updatePlayheadUI();
              drawWaveform();
              send({ type: "seek", time: targetTime });
            }
            return;
          }

          const localX = e.clientX - rect.left;
          const targetTime = Math.max(0, Math.min(state.duration, (localX - g.scrollX) / g.pxPerSec));

          if (state.isPlaying) {
            const idx = (state.sections || []).findIndex((s) => targetTime >= s.startTime && targetTime < s.endTime);
            if (idx >= 0) send({ type: "jumpSection", sectionIndex: idx });
          } else {
            userScrollOffset = 0;
            snapTime = targetTime;
            updatePlayheadUI();
            drawWaveform();
            send({ type: "seek", time: targetTime });
          }
        }

        els.waveformCanvas.addEventListener("pointerup", (e) => endWaveformPointer(e, false));
        els.waveformCanvas.addEventListener("pointercancel", (e) => endWaveformPointer(e, true));

        els.progressBarTrack.addEventListener("pointerdown", (e) => {
          if (!state || state.duration <= 0) return;
          const rect = els.progressBarTrack.getBoundingClientRect();
          const frac = Math.max(0, Math.min(1, (e.clientX - rect.left) / Math.max(1, rect.width)));
          const targetSec = frac * state.duration;
          if (state.isPlaying) {
            const sections = Array.isArray(state.sections) ? state.sections : [];
            const idx = sections.findIndex((sec) => targetSec >= sec.startTime && targetSec < sec.endTime);
            if (idx >= 0) send({ type: "jumpSection", sectionIndex: idx });
          } else {
            send({ type: "seek", time: targetSec });
          }
        });

        // Wire controls
        els.authForm.addEventListener("submit", (e) => {
          e.preventDefault();
          send({ type: "auth", password: els.authPassword.value });
        });
        els.counterBox.addEventListener("click", () => {
          showBarBeatSub = !showBarBeatSub;
          updatePlayheadUI();
        });
        els.viewModeSelect.addEventListener("change", (e) => switchToViewMode(e.target.value));
        els.mobViewModeSelect.addEventListener("change", (e) => switchToViewMode(e.target.value));
        els.rtzBtn.addEventListener("click", () => {
          if (waveWheelSeekTimer) { clearTimeout(waveWheelSeekTimer); waveWheelSeekTimer = null; }
          userScrollOffset = 0;
          send({ type: "rtz" });
        });
        els.mobRtzBtn.addEventListener("click", () => {
          if (waveWheelSeekTimer) { clearTimeout(waveWheelSeekTimer); waveWheelSeekTimer = null; }
          userScrollOffset = 0;
          send({ type: "rtz" });
        });
        els.playBtn.addEventListener("click", () => send({ type: "playPause" }));
        els.mobPlayBtn.addEventListener("click", () => send({ type: "playPause" }));
        els.fadeBtn.addEventListener("click", () => send({ type: "fade" }));
        els.mobFadeBtn.addEventListener("click", () => send({ type: "fade" }));
        els.padFireBtn.addEventListener("click", () => send({ type: "togglePad" }));
        els.mobPadFireBtn.addEventListener("click", () => send({ type: "togglePad" }));
        els.timelineModeSelect.addEventListener("change", (e) => setTimelineMode(e.target.value));

        els.tracksModeBtn.addEventListener("click", () => setDesktopMode("tracks"));
        els.busesBtn.addEventListener("click", () => setDesktopMode("buses"));
        els.padPlayerBtn.addEventListener("click", () => setDesktopMode("pad"));
        els.clearSolosBtn.addEventListener("click", () => send({ type: "clearAllSolos" }));
        els.mobClearSolosBtn.addEventListener("click", () => send({ type: "clearAllSolos" }));
        els.muteMidiBtn.addEventListener("click", () => send({ type: "toggleMuteMIDI" }));
        els.mobMuteMidiBtn.addEventListener("click", () => send({ type: "toggleMuteMIDI" }));
        els.loop1xBtn.addEventListener("click", () => send({ type: "toggleSingleLoop" }));
        els.mobLoop1xBtn.addEventListener("click", () => send({ type: "toggleSingleLoop" }));
        els.loopInfBtn.addEventListener("click", () => send({ type: "toggleInfiniteLoop" }));
        els.mobLoopInfBtn.addEventListener("click", () => send({ type: "toggleInfiniteLoop" }));

        els.padLinkBtn.addEventListener("click", () => send({ type: "togglePadLink" }));
        els.mobPadLinkBtn.addEventListener("click", () => send({ type: "togglePadLink" }));
        els.padPackSelect.addEventListener("change", (e) => send({ type: "setPadPack", padPackId: e.target.value }));
        els.mobPadPackSelect.addEventListener("change", (e) => send({ type: "setPadPack", padPackId: e.target.value }));
        els.mobPadMuteBtn.addEventListener("click", () => send({ type: "togglePadMute" }));
        els.mobPadSoloBtn.addEventListener("click", () => send({ type: "togglePadSolo" }));

        for (const btn of els.mobileTabBar.querySelectorAll(".mob-tab-btn")) {
          btn.addEventListener("click", () => setMobileTab(btn.dataset.tab));
        }

        els.transitionPopoverBackdrop.addEventListener("click", closeTransitionPopover);
        els.setlistCarousel.addEventListener("scroll", () => {
          if (openTransitionSongIndex !== null) closeTransitionPopover();
        });
        document.addEventListener("keydown", (e) => {
          if (e.key === "Escape" && openTransitionSongIndex !== null) {
            closeTransitionPopover();
          }
        });

        els.offlineRetryBtn.addEventListener("click", () => {
          els.offlineStatusText.textContent = "Checking connection...";
          if (retryTimer) { clearTimeout(retryTimer); retryTimer = null; }
          if (ws) {
            const prev = ws;
            ws = null;
            try { prev.close(); } catch (_) {}
          }
          connect();
        });

        window.addEventListener("beforeunload", () => {
          isIntentionalUnload = true;
          if (offlineShowTimer) { clearTimeout(offlineShowTimer); offlineShowTimer = null; }
          if (retryTimer) { clearTimeout(retryTimer); retryTimer = null; }
        });

        window.addEventListener("resize", () => {
          syncResponsiveViews();
          hideLaneMarkerTooltip(false);
          if (openTransitionSongIndex !== null) closeTransitionPopover();
          if (timelineMode === "waveform" || timelineMode === "waveform-full") drawWaveform();
          else if (timelineMode === "progress") renderProgressSections();
        });

        for (const scroller of [els.tracksScroller, els.busesScroller]) {
          scroller.addEventListener("wheel", (e) => {
            if (scroller.scrollWidth > scroller.clientWidth && Math.abs(e.deltaY) > Math.abs(e.deltaX)) {
              e.preventDefault();
              scroller.scrollLeft += e.deltaY;
            }
          }, { passive: false });
        }

        connect();
      })();
      </script>
    </body>
    </html>
    """
    }
}
