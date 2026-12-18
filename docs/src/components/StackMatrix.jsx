import { useState } from 'react';
import stalactiteArt from '../assets/stalactite.txt?raw';

const ART_LINES = stalactiteArt
  .replace(/\s+$/, '')
  .split('\n')
  .map((line) => line.replace(/\s+$/, ''));
const ART_ROWS = ART_LINES.length;
const ART_COLS = Math.max(...ART_LINES.map((line) => line.length));

const TONE_RAMP = [
  '#52525B',
  '#5E5E68',
  '#6B6B75',
  '#787882',
  '#85858F',
  '#92929C',
  '#9F9FA8',
  '#ACACB4',
  '#B9B9C0',
  '#C5C5CB',
  '#D0D0D5',
  '#DADADF',
  '#E2E2E6',
  '#E9E9ED',
  '#EFEFF2',
  '#F5F5F7',
  '#FAFAFB',
  '#FFFFFF',
  '#FFFFFF',
  '#FFFFFF',
];
const TONE_GLOW = [
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0.25, 0.35, 0.45, 0.6, 0.85,
];

const TONE_RGB = TONE_RAMP.map((hex) => [
  parseInt(hex.slice(1, 3), 16),
  parseInt(hex.slice(3, 5), 16),
  parseInt(hex.slice(5, 7), 16),
]);

const ART_DENSITY = { '░': 0.68, '▒': 1, '▓': 1.16 };
const ART_TOP_SHADE = 0.18;

function toneForRow(index) {
  const progress =
    (index / Math.max(1, ART_ROWS - 1)) * (TONE_RGB.length - 1);
  const lower = Math.floor(progress);
  const upper = Math.min(TONE_RGB.length - 1, lower + 1);
  const mix = progress - lower;
  const from = TONE_RGB[lower];
  const to = TONE_RGB[upper];
  const rgb = from.map((channel, i) =>
    Math.round(channel + (to[i] - channel) * mix),
  );
  const glow =
    TONE_GLOW[lower] + (TONE_GLOW[upper] - TONE_GLOW[lower]) * mix;

  return {
    rgb,
    textShadow:
      glow > 0
        ? `0 0 ${(5 + ((glow - 0.25) / 0.6) * 5).toFixed(2)}px rgba(255, 255, 255, ${glow.toFixed(3)})`
        : undefined,
  };
}

const ART_ROW_DATA = ART_LINES.map((line, index) => {
  const { rgb, textShadow } = toneForRow(index);
  const darkness =
    1 - ART_TOP_SHADE * (1 - index / Math.max(1, ART_ROWS - 1));
  const densityStyles = {};

  for (const glyph of Object.keys(ART_DENSITY)) {
    const factor = darkness * ART_DENSITY[glyph];
    densityStyles[glyph] = {
      color: `rgb(${rgb
        .map((channel) => Math.min(255, Math.round(channel * factor)))
        .join(', ')})`,
    };
  }

  return {
    style: { color: `rgb(${rgb.join(', ')})`, textShadow },
    cells: Array.from(line, (char) => ({
      char,
      style: densityStyles[char],
    })),
  };
});

function AsciiStalactites() {
  return (
    <pre className="ascii-stalactites" aria-hidden="true" translate="no">
      {ART_LINES.map((line, index) => {
        const tipIndex = index - (ART_ROWS - 3);
        const tipClass =
          tipIndex >= 0
            ? ` ascii-row--tip ascii-row--tip-${tipIndex}`
            : '';

        return (
          <span
            key={index}
            className={`ascii-row ascii-row-${index}${tipClass}`}
            style={ART_ROW_DATA[index].style}
          >
            {ART_ROW_DATA[index].cells.map((cell, cellIndex) =>
              cell.style ? (
                <span key={cellIndex} style={cell.style}>
                  {cell.char}
                </span>
              ) : (
                cell.char
              ),
            )}
            {'\n'}
          </span>
        );
      })}
    </pre>
  );
}

const ASCII_DROP_LINES = [
  '       .       ',
  '      .:.      ',
  '     /: :\\     ',
  '    /*   *\\    ',
  '   |+     +|   ',
  '   |:     :|   ',
  '    \\·   ·/    ',
  '     `---´     ',
];

const DRIPS = [
  { id: 'left', tipCol: 29, tipRow: 22, delaySec: 0 },
  { id: 'deep', tipCol: 52.5, tipRow: 37, delaySec: 0.93 },
  { id: 'right-mid', tipCol: 83.5, tipRow: 32, delaySec: 1.87 },
];

function tipLeftPercent(tipRow, tipCol) {
  const centeredOffset = (ART_COLS - ART_LINES[tipRow].length) / 2;
  return ((centeredOffset + tipCol) / ART_COLS) * 100;
}

function FileDocumentIcon() {
  return (
    <svg
      width="16"
      height="16"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="2"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      <path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8l-5-5Z" />
      <path d="M14 3v5h5" />
      <path d="M9 13h6M9 17h4" />
    </svg>
  );
}

function DripColumn({ delaySec, leftPercent, topPercent }) {
  const [paused, setPaused] = useState(false);

  return (
    <div
      className={`stalactite-column ${paused ? 'is-paused' : ''}`}
      onMouseEnter={() => setPaused(true)}
      onMouseLeave={() => setPaused(false)}
      style={{
        '--drip-delay': `${delaySec}s`,
        left: `${leftPercent}%`,
        top: `${topPercent}%`,
      }}
    >
      <div className="drip-zone" aria-hidden="true">
        <span className="drip-neck">:</span>
        <div className="falling-drop">
          <span className="ascii-droplet">
            <pre className="ascii-drop-frame" translate="no">
              {ASCII_DROP_LINES.join('\n')}
            </pre>
            <span className="droplet-core">
              <FileDocumentIcon />
            </span>
          </span>
        </div>
        <span className="surface-ripple" translate="no">
          ( . )
        </span>
      </div>
    </div>
  );
}

export default function StackMatrix({ ariaLabel }) {
  return (
    <aside className="stalactite-showcase" aria-label={ariaLabel}>
      <div className="stalactite-stage-wrap">
        <AsciiStalactites />
        <div className="stalactite-streams">
          {DRIPS.map((drip) => (
            <DripColumn
              key={drip.id}
              delaySec={drip.delaySec}
              leftPercent={tipLeftPercent(drip.tipRow, drip.tipCol)}
              topPercent={((drip.tipRow + 1) / ART_ROWS) * 100}
            />
          ))}
        </div>
      </div>
    </aside>
  );
}
