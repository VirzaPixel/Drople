import { useState } from 'react';

const SCREEN_IDS = ['devices', 'files', 'notes'];

const SCAN_NODE_META = [
  { id: 'linux', kind: 'laptop', spot: 'a' },
  { id: 'pixel', kind: 'phone', spot: 'b' },
  { id: 'tablet', kind: 'tablet', spot: 'c' },
];

const FILE_TAB_IDS = ['all', 'in', 'out'];

function AppIcon({ name, size = 18, filled = false }) {
  const p = {
    width: size,
    height: size,
    viewBox: '0 0 24 24',
    fill: 'none',
    stroke: 'currentColor',
    strokeWidth: 1.8,
    strokeLinecap: 'round',
    strokeLinejoin: 'round',
    'aria-hidden': true,
  };
  if (name === 'wifi') {
    return (
      <svg {...p}>
        <path d="M2.5 8.5a14 14 0 0 1 19 0" />
        <path d="M5.8 12.2a9.5 9.5 0 0 1 12.4 0" />
        <path d="M9 15.7a5 5 0 0 1 6 0" />
        <circle cx="12" cy="19" r="1.3" fill="currentColor" stroke="none" />
      </svg>
    );
  }
  if (name === 'person') {
    return (
      <svg {...p}>
        <circle cx="12" cy="8" r="3.4" />
        <path d="M5.5 19a6.5 6.5 0 0 1 13 0" />
      </svg>
    );
  }
  if (name === 'chat') {
    return (
      <svg {...p}>
        <path d="M4 6.5A2.5 2.5 0 0 1 6.5 4h11A2.5 2.5 0 0 1 20 6.5v7a2.5 2.5 0 0 1-2.5 2.5H10l-4.5 3.5V16A2.5 2.5 0 0 1 4 13.5z" />
      </svg>
    );
  }
  if (name === 'key') {
    return (
      <svg {...p}>
        <circle cx="8" cy="12" r="3.4" />
        <path d="M11.4 12H21M17 12v3M20 12v2.5" />
      </svg>
    );
  }
  if (name === 'chevron-down') {
    return (
      <svg {...p}>
        <path d="M6 9.5l6 6 6-6" />
      </svg>
    );
  }
  if (name === 'dialpad') {
    return (
      <svg {...p}>
        <circle cx="7" cy="6" r="1" fill="currentColor" stroke="none" />
        <circle cx="12" cy="6" r="1" fill="currentColor" stroke="none" />
        <circle cx="17" cy="6" r="1" fill="currentColor" stroke="none" />
        <circle cx="7" cy="12" r="1" fill="currentColor" stroke="none" />
        <circle cx="12" cy="12" r="1" fill="currentColor" stroke="none" />
        <circle cx="17" cy="12" r="1" fill="currentColor" stroke="none" />
        <circle cx="12" cy="18" r="1" fill="currentColor" stroke="none" />
      </svg>
    );
  }
  if (name === 'qr') {
    return (
      <svg {...p}>
        <path d="M4 9V5.5A1.5 1.5 0 0 1 5.5 4H9M15 4h3.5A1.5 1.5 0 0 1 20 5.5V9M20 15v3.5a1.5 1.5 0 0 1-1.5 1.5H15M9 20H5.5A1.5 1.5 0 0 1 4 18.5V15" />
        <path d="M8 8h2.5v2.5H8zM13.5 8H16v2.5h-2.5zM8 13.5h2.5V16H8zM14.5 14h1.2v1.2h-1.2z" />
      </svg>
    );
  }
  if (name === 'refresh') {
    return (
      <svg {...p}>
        <path d="M20 11a8 8 0 0 0-13.7-4.6L4 8.6" />
        <path d="M4 4v4.6h4.6" />
        <path d="M4 13a8 8 0 0 0 13.7 4.6L20 15.4" />
        <path d="M20 20v-4.6h-4.6" />
      </svg>
    );
  }
  if (name === 'laptop') {
    return (
      <svg {...p}>
        <rect x="4" y="5" width="16" height="10" rx="1.6" />
        <path d="M2.5 18.5h19" />
      </svg>
    );
  }
  if (name === 'tablet') {
    return (
      <svg {...p}>
        <rect x="5" y="3.5" width="14" height="17" rx="2" />
        <path d="M11 17.5h2" />
      </svg>
    );
  }
  if (name === 'phone') {
    return (
      <svg {...p}>
        <rect x="7" y="3" width="10" height="18" rx="2.2" />
        <path d="M11 18h2" />
      </svg>
    );
  }
  if (name === 'send') {
    return (
      <svg {...p}>
        <path d="M21 3.5L10.5 14" />
        <path d="M21 3.5l-6.5 17-4-7.5L3 9z" />
      </svg>
    );
  }
  if (name === 'link-off') {
    return (
      <svg {...p}>
        <path d="M9 15l-2.5 2.5a3.5 3.5 0 0 1-5-5L4 10" />
        <path d="M15 9l2.5-2.5a3.5 3.5 0 0 1 5 5L20 14" />
        <path d="M3 3l18 18" />
      </svg>
    );
  }
  if (name === 'upload') {
    return (
      <svg {...p}>
        <path d="M12 16V4M7.5 8.5L12 4l4.5 4.5" />
        <path d="M4 15.5v2.5A2 2 0 0 0 6 20h12a2 2 0 0 0 2-2v-2.5" />
      </svg>
    );
  }
  if (name === 'download') {
    return (
      <svg {...p}>
        <path d="M12 4v12M7.5 11.5L12 16l4.5-4.5" />
        <path d="M4 18.5h16" />
      </svg>
    );
  }
  if (name === 'search') {
    return (
      <svg {...p}>
        <circle cx="11" cy="11" r="6.5" />
        <path d="M16 16l4.5 4.5" />
      </svg>
    );
  }
  if (name === 'plus') {
    return (
      <svg {...p}>
        <path d="M12 5v14M5 12h14" />
      </svg>
    );
  }
  if (name === 'copy') {
    return (
      <svg {...p}>
        <rect x="8.5" y="8.5" width="11" height="11" rx="2" />
        <path d="M5.5 15.5A2 2 0 0 1 4.5 14V6a2 2 0 0 1 2-2h7.5a2 2 0 0 1 1.4.6" />
      </svg>
    );
  }
  if (name === 'star') {
    return (
      <svg {...p} fill={filled ? 'currentColor' : 'none'}>
        <path d="M12 3.8l2.5 5.1 5.6.8-4 3.9.9 5.6-5-2.6-5 2.6.9-5.6-4-3.9 5.6-.8z" />
      </svg>
    );
  }
  if (name === 'trash') {
    return (
      <svg {...p}>
        <path d="M4.5 7h15M9.5 7V5.2A1.2 1.2 0 0 1 10.7 4h2.6a1.2 1.2 0 0 1 1.2 1.2V7" />
        <path d="M6.5 7l.8 11.8A1.7 1.7 0 0 0 9 20.5h6a1.7 1.7 0 0 0 1.7-1.7L17.5 7" />
      </svg>
    );
  }
  if (name === 'folder') {
    return (
      <svg {...p}>
        <path d="M3.5 7a2 2 0 0 1 2-2h4l2 2h7a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2h-13a2 2 0 0 1-2-2z" />
      </svg>
    );
  }
  if (name === 'devices') {
    return (
      <svg {...p}>
        <path d="M12 12h.01" />
        <path d="M5.6 5.6a9 9 0 0 1 12.8 0" />
        <path d="M8.5 8.5a5 5 0 0 1 7 0" />
        <circle cx="12" cy="12" r="1.4" fill="currentColor" stroke="none" />
      </svg>
    );
  }
  if (name === 'edit-note') {
    return (
      <svg {...p}>
        <path d="M4 5.5h16v13H4z" />
        <path d="M8 9.5h8M8 13.5h5" />
      </svg>
    );
  }
  if (name === 'check') {
    return (
      <svg {...p}>
        <path d="M5 12.5l4.5 4.5L19 7.5" />
      </svg>
    );
  }
  if (name === 'arrow-left') {
    return (
      <svg {...p}>
        <path d="M19 12H5M11 6l-6 6 6 6" />
      </svg>
    );
  }
  if (name === 'settings') {
    return (
      <svg {...p}>
        <circle cx="12" cy="12" r="3.2" />
        <path d="M19.4 15a1.7 1.7 0 0 0 .3 1.9l.1.1a2 2 0 0 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.9-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 0 1-4 0v-.2a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.9.3l-.1.1a2 2 0 0 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.9 1.7 1.7 0 0 0-1.5-1H3a2 2 0 0 1 0-4h.2a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.9l-.1-.1a2 2 0 0 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.9.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 0 1 4 0v.2a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.9-.3l.1-.1a2 2 0 0 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.9V9a1.7 1.7 0 0 0 1.5 1h.2a2 2 0 0 1 0 4h-.2a1.7 1.7 0 0 0-1.5 1z" />
      </svg>
    );
  }
  return null;
}

function TabIcon({ id }) {
  if (id === 'devices') return <AppIcon name="devices" size={19} />;
  if (id === 'files') return <AppIcon name="folder" size={19} />;
  return <AppIcon name="edit-note" size={19} />;
}

export default function AppPreview({ copy }) {
  const [activeScreen, setActiveScreen] = useState('devices');
  const [peerConnected, setPeerConnected] = useState(true);
  const [codeOpen, setCodeOpen] = useState(false);
  const [adbTargetOn, setAdbTargetOn] = useState(true);
  const [manualOpen, setManualOpen] = useState(false);
  const [scanTick, setScanTick] = useState(0);
  const [fileTab, setFileTab] = useState('all');
  const [fileQuery, setFileQuery] = useState('');
  const [noteFilter, setNoteFilter] = useState('all');
  const [favoriteMap, setFavoriteMap] = useState({ n1: true, n2: false, n3: false });

  const screens = SCREEN_IDS.map((id) => ({ id, label: copy.screens[id] }));
  const scanNodes = SCAN_NODE_META.map((node) => ({
    ...node,
    name: copy.scanNodes[node.id],
  }));
  const fileTabs = FILE_TAB_IDS.map((id) => ({ id, label: copy.files.tabs[id] }));
  const transfers = [
    {
      id: 'presentation',
      name: 'presentation.pdf',
      meta: copy.files.workstationMeta,
      direction: 'out',
      status: 'active',
      size: '64 KiB / 96 KiB',
      pct: 68,
    },
    {
      id: 'incoming',
      name: copy.files.incomingName,
      meta: copy.files.incomingMeta,
      direction: 'in',
      status: 'done',
      size: copy.files.verifiedSize,
      pct: 100,
    },
  ];
  const notes = copy.notes.items.map((note) => ({
    ...note,
    favorite: Boolean(favoriteMap[note.id]),
  }));
  const favoriteCount = notes.filter((note) => note.favorite).length;

  function toggleFavorite(id) {
    setFavoriteMap((prev) => ({ ...prev, [id]: !prev[id] }));
  }

  function renderDevices() {
    return (
      <div className="pa-screen">
        <button type="button" className="pa-chat-tile">
          <span className="pa-chat-avatar">
            <AppIcon name="chat" size={22} />
          </span>
          <span className="pa-chat-copy">
            <span className="pa-chat-title">{copy.devices.chatTitle}</span>
            <span className="pa-chat-sub">{copy.devices.chatSub}</span>
          </span>
          <span className="pa-chat-time">09:41</span>
        </button>

        <div className="pa-section-head">
          <h3 className="pa-section-title">{copy.devices.sectionTitle}</h3>
        </div>

        <div className={`pa-card pa-code-card ${codeOpen ? 'is-open' : ''}`}>
          <button
            type="button"
            className="pa-code-toggle"
            onClick={() => setCodeOpen((v) => !v)}
            aria-expanded={codeOpen}
          >
            <span className="pa-icon-tile">
              <AppIcon name="key" size={18} />
            </span>
            <span className="pa-code-copy">
              <span className="pa-code-title">{copy.devices.codeTitle}</span>
              <span className="pa-code-sub">
                {codeOpen ? copy.devices.codeHide : copy.devices.codeShow}
              </span>
            </span>
            <span className={`pa-chevron ${codeOpen ? 'is-open' : ''}`}>
              <AppIcon name="chevron-down" size={18} />
            </span>
          </button>
          {codeOpen && (
            <div className="pa-code-panel">
              <div className="pa-code-chars">
                {['D', '7', 'K', '2', 'M', '9'].map((char, index) => (
                  <span className="pa-code-char" key={index}>
                    {char}
                  </span>
                ))}
              </div>
              <div className="pa-code-actions">
                <button type="button" className="pa-pill-btn">
                  <AppIcon name="copy" size={13} />
                  {copy.devices.copyCode}
                </button>
                <button type="button" className="pa-pill-btn">
                  <AppIcon name="qr" size={13} />
                  {copy.devices.viewQr}
                </button>
              </div>
            </div>
          )}
        </div>

        <button type="button" className="pa-card pa-row-card">
          <AppIcon name="dialpad" size={18} />
          <span className="pa-row-card-text">{copy.devices.enterCode}</span>
          <AppIcon name="qr" size={18} />
        </button>

        <div className="pa-radar-card">
          <div className="pa-radar-head">
            <span className="pa-radar-title">{copy.devices.detectTitle}</span>
            <AppIcon name="wifi" size={15} />
            <span className="pa-radar-online">
              {copy.devices.onlineCount(peerConnected ? 1 : 0)}
            </span>
            <button
              type="button"
              className="pa-icon-btn pa-icon-btn--sm"
              onClick={() => setScanTick((v) => v + 1)}
              aria-label={copy.devices.rescan}
            >
              <AppIcon name="refresh" size={15} />
            </button>
          </div>
          <div className="pa-radar" key={scanTick}>
            <span className="pa-radar-ring pa-radar-ring--1" aria-hidden="true" />
            <span className="pa-radar-ring pa-radar-ring--2" aria-hidden="true" />
            <span className="pa-radar-ring pa-radar-ring--3" aria-hidden="true" />
            <span className="pa-radar-ping" aria-hidden="true" />
            <span className="pa-radar-ping pa-radar-ping--delay" aria-hidden="true" />
            <div className="pa-radar-self">
              <span className="pa-radar-self-badge">
                <AppIcon name="phone" size={18} />
              </span>
              <span className="pa-radar-self-name">{copy.devices.selfName}</span>
            </div>
            <div className="pa-radar-node pa-radar-node--a">
              <span className="pa-radar-node-badge">
                <AppIcon name="laptop" size={15} />
              </span>
              <span className="pa-radar-node-name" translate="no">
                {copy.scanNodes.linux}
              </span>
              <span className={`pa-radar-node-status ${peerConnected ? 'is-on' : ''}`}>
                {peerConnected ? copy.devices.nodeConnected : copy.devices.nodeStandby}
              </span>
            </div>
          </div>
        </div>

        <div className="pa-section-head">
          <h3 className="pa-section-title">{copy.devices.nearestTitle}</h3>
          <p className="pa-section-sub">{copy.devices.nearestSub}</p>
        </div>

        <div className="pa-card pa-peer-card">
          <div className="pa-peer-top">
            <span className={`pa-icon-tile pa-icon-tile--board ${peerConnected ? 'is-on' : ''}`}>
              <AppIcon name="laptop" size={18} />
            </span>
            <span className="pa-peer-copy">
              <span className="pa-peer-name-row">
                <span className="pa-peer-name" translate="no">
                  {copy.scanNodes.linux}
                </span>
                <span className="pa-peer-code">849201</span>
              </span>
              <span className="pa-peer-meta">
                <span className={`pa-status-dot ${peerConnected ? 'is-on' : ''}`} />
                {peerConnected ? copy.devices.peerMetaConnected : copy.devices.peerMetaAway}
              </span>
            </span>
          </div>
          <div className="pa-peer-actions">
            {peerConnected ? (
              <>
                <button type="button" className="pa-btn pa-btn--ghost">
                  <AppIcon name="send" size={14} />
                  {copy.devices.sendFiles}
                </button>
                <button
                  type="button"
                  className="pa-btn pa-btn--danger"
                  onClick={() => setPeerConnected(false)}
                >
                  <AppIcon name="link-off" size={14} />
                  {copy.devices.disconnect}
                </button>
              </>
            ) : (
              <button
                type="button"
                className="pa-btn pa-btn--ghost"
                onClick={() => setPeerConnected(true)}
              >
                <AppIcon name="send" size={14} />
                {copy.devices.connect}
              </button>
            )}
          </div>
        </div>
      </div>
    );
  }

  function renderFiles() {
    const query = fileQuery.trim().toLowerCase();
    const visible = transfers.filter((item) => {
      if (fileTab === 'in' && item.direction !== 'in') return false;
      if (fileTab === 'out' && item.direction !== 'out') return false;
      return item.name.toLowerCase().includes(query);
    });

    return (
      <div className="pa-screen">
        <div className="pa-section-head">
          <h3 className="pa-section-title">{copy.files.title}</h3>
          <p className="pa-section-sub">{copy.files.sub}</p>
        </div>

        <div className="pa-action-row">
          <button type="button" className="pa-btn pa-btn--primary">
            <AppIcon name="upload" size={16} />
            {copy.files.sendFile}
          </button>
          <button type="button" className="pa-btn pa-btn--square" aria-label={copy.files.scanQr}>
            <AppIcon name="qr" size={18} />
          </button>
        </div>

        <div className="pa-stats-row">
          <div className="pa-stat-card">
            <span className="pa-stat-label">
              <AppIcon name="wifi" size={12} />
              {copy.files.wifiSpeed}
            </span>
            <span className="pa-stat-value">0.0 MB/s</span>
            <span className="pa-stat-sub">{copy.files.standby}</span>
          </div>
          <div className="pa-stat-card">
            <span className="pa-stat-label">
              <AppIcon name="download" size={12} />
              {copy.files.totalReceived}
            </span>
            <span className="pa-stat-value">{copy.files.receivedValue}</span>
            <span className="pa-stat-sub">{copy.files.oneFile}</span>
          </div>
        </div>

        <div className="pa-storage-card">
          <div className="pa-storage-row">
            <span>{copy.files.storage}</span>
            <span>{copy.files.freeSpace}</span>
          </div>
          <div className="pa-progress">
            <span style={{ width: '62%' }} />
          </div>
          <div className="pa-storage-sub">{copy.files.usedSpace}</div>
        </div>

        <div className="pa-chips">
          {fileTabs.map((tab) => (
            <button
              key={tab.id}
              type="button"
              className={`pa-chip ${fileTab === tab.id ? 'is-active' : ''}`}
              onClick={() => setFileTab(tab.id)}
            >
              {fileTab === tab.id && <AppIcon name="check" size={11} />}
              {tab.label}
            </button>
          ))}
        </div>

        <label className="pa-search">
          <AppIcon name="search" size={15} />
          <input
            type="search"
            value={fileQuery}
            onChange={(event) => setFileQuery(event.target.value)}
            placeholder={copy.files.searchPlaceholder}
            aria-label={copy.files.searchAria}
          />
        </label>

        {visible.length === 0 ? (
          <div className="pa-empty">
            <span className="pa-empty-icon">
              <AppIcon name="folder" size={22} />
            </span>
            <span className="pa-empty-title">{copy.files.emptyTitle}</span>
            <span className="pa-empty-sub">{copy.files.emptySub}</span>
          </div>
        ) : (
          visible.map((item) => (
            <div className="pa-card pa-transfer-card" key={item.id}>
              <div className="pa-transfer-top">
                <span className="pa-icon-tile">
                  <AppIcon name={item.status === 'active' ? 'upload' : 'folder'} size={16} />
                </span>
                <span className="pa-transfer-copy">
                  <span className="pa-transfer-name" translate="no">
                    {item.name}
                  </span>
                  <span className="pa-transfer-meta">{item.meta}</span>
                </span>
                <span className="pa-transfer-pct">{item.pct}%</span>
              </div>
              <div className="pa-progress">
                <span style={{ width: `${item.pct}%` }} />
              </div>
              <div className="pa-transfer-foot">
                <span>{item.size}</span>
                <span className={`pa-badge ${item.status === 'active' ? 'is-on' : ''}`}>
                  {item.status === 'active' ? copy.files.sending : copy.files.done}
                </span>
              </div>
            </div>
          ))
        )}
      </div>
    );
  }

  function renderNotes() {
    const visible = notes.filter((note) => (noteFilter === 'fav' ? note.favorite : true));
    return (
      <div className="pa-screen">
        <div className="pa-section-head">
          <h3 className="pa-section-title">{copy.notes.title}</h3>
          <p className="pa-section-sub">{copy.notes.count(notes.length, favoriteCount)}</p>
        </div>

        <div className="pa-notes-actions">
          <label className="pa-search">
            <AppIcon name="search" size={15} />
            <input
              type="search"
              placeholder={copy.notes.searchPlaceholder}
              aria-label={copy.notes.searchAria}
            />
          </label>
          <button type="button" className="pa-btn pa-btn--primary pa-btn--small">
            <AppIcon name="plus" size={15} />
            {copy.notes.newNote}
          </button>
        </div>

        <div className="pa-chips">
          <button
            type="button"
            className={`pa-chip ${noteFilter === 'all' ? 'is-active' : ''}`}
            onClick={() => setNoteFilter('all')}
          >
            {noteFilter === 'all' && <AppIcon name="check" size={11} />}
            {copy.notes.filterAll}
          </button>
          <button
            type="button"
            className={`pa-chip ${noteFilter === 'fav' ? 'is-active' : ''}`}
            onClick={() => setNoteFilter('fav')}
          >
            {noteFilter === 'fav' && <AppIcon name="check" size={11} />}
            {copy.notes.filterFav}
          </button>
        </div>

        {visible.map((note) => (
          <article className="pa-card pa-note-card" key={note.id}>
            <div className="pa-note-head">
              <h4 className="pa-note-title">{note.title}</h4>
              <button
                type="button"
                className={`pa-note-icon ${note.favorite ? 'is-fav' : ''}`}
                onClick={() => toggleFavorite(note.id)}
                aria-label={copy.notes.favoriteAria(note.title)}
                aria-pressed={note.favorite}
              >
                <AppIcon name="star" size={15} filled={note.favorite} />
              </button>
              <button type="button" className="pa-note-icon" aria-label={copy.notes.copyNote}>
                <AppIcon name="copy" size={14} />
              </button>
              <button type="button" className="pa-note-icon" aria-label={copy.notes.deleteNote}>
                <AppIcon name="trash" size={14} />
              </button>
            </div>
            <div className="pa-note-preview"><span>{note.preview}</span></div>
            <div className="pa-note-foot">
              <span className="pa-note-device">
                <AppIcon name="phone" size={11} />
                {copy.notes.deviceThis}
              </span>
              <span>{note.time}</span>
            </div>
          </article>
        ))}

        {visible.length === 0 && (
          <div className="pa-empty">
            <span className="pa-empty-icon">
              <AppIcon name="star" size={22} />
            </span>
            <span className="pa-empty-title">{copy.notes.emptyTitle}</span>
            <span className="pa-empty-sub">{copy.notes.emptySub}</span>
          </div>
        )}
      </div>
    );
  }

  function renderWireless() {
    return (
      <div className="pa-screen">
        <div className="pa-section-head pa-section-head--row">
          <div className="pa-section-copy">
            <h3 className="pa-section-title">{copy.wireless.title}</h3>
            <p className="pa-section-sub">{copy.wireless.sub}</p>
          </div>
          <button
            type="button"
            className="pa-refresh-btn"
            onClick={() => setAdbTargetOn((v) => !v)}
            aria-label={copy.wireless.refresh}
          >
            <AppIcon name="refresh" size={16} />
          </button>
        </div>

        <div className={`pa-card pa-wireless-card ${adbTargetOn ? 'is-on' : ''}`}>
          <div className="pa-wireless-head">
            <AppIcon name="wifi" size={17} />
            <span className="pa-wireless-title">{copy.wireless.title}</span>
          </div>

          {adbTargetOn ? (
            <>
              <div className="pa-wireless-status is-on" translate="no">
                {copy.wireless.active}
              </div>
              <div className="pa-endpoint">
                <span className="pa-endpoint-val" translate="no">
                  192.168.1.24:37291
                </span>
                <button
                  type="button"
                  className="pa-copy-btn"
                  aria-label={copy.wireless.copy}
                  onClick={() => {
                    navigator.clipboard?.writeText('192.168.1.24:37291').catch(() => {});
                  }}
                >
                  <AppIcon name="copy" size={15} />
                </button>
              </div>
            </>
          ) : (
            <>
              <div className="pa-wireless-status">{copy.wireless.inactive}</div>
              <p className="pa-wireless-warn">{copy.wireless.detectWarn}</p>
              <button
                type="button"
                className="pa-expand-toggle"
                onClick={() => setManualOpen((v) => !v)}
              >
                <span className="pa-expand-copy">
                  <span className="pa-expand-title">{copy.wireless.manualTitle}</span>
                  <span className="pa-expand-sub">{copy.wireless.manualSub}</span>
                </span>
                <span className={`pa-chevron ${manualOpen ? 'is-open' : ''}`}>
                  <AppIcon name="chevron-down" size={16} />
                </span>
              </button>
              {manualOpen && (
                <div className="pa-manual-row">
                  <input
                    className="pa-input"
                    placeholder={copy.wireless.portPlaceholder}
                    inputMode="numeric"
                    defaultValue="5555"
                    aria-label={copy.wireless.portPlaceholder}
                  />
                  <button type="button" className="pa-btn pa-btn--primary pa-btn--small">
                    {copy.wireless.save}
                  </button>
                </div>
              )}
              <button
                type="button"
                className="pa-btn pa-btn--primary pa-btn--full pa-wireless-enable"
                onClick={() => setAdbTargetOn(true)}
              >
                <AppIcon name="settings" size={15} />
                {copy.wireless.enable}
              </button>
            </>
          )}
          <p className="pa-wireless-note">{copy.wireless.authNote}</p>
        </div>
      </div>
    );
  }

  function renderScreenBody() {
    if (activeScreen === 'files') return renderFiles();
    if (activeScreen === 'notes') return renderNotes();
    if (activeScreen === 'wireless') return renderWireless();
    return renderDevices();
  }

  return (
    <div className="preview-shell">
      <div className="preview-stage">
        <div className="phone-mockup" aria-label={copy.phone.aria}>
          <div className="phone-side-btn phone-side-btn--action" aria-hidden="true" />
          <div className="phone-side-btn phone-side-btn--vol-up" aria-hidden="true" />
          <div className="phone-side-btn phone-side-btn--vol-down" aria-hidden="true" />
          <div className="phone-side-btn phone-side-btn--power" aria-hidden="true" />
          <div className="phone-bezel">
            <div className={`phone-screen ${activeScreen === 'wireless' ? 'is-subpage' : ''}`}>
              <div className="phone-status">
                <span className="phone-time">09:41</span>
                <span className="phone-island" aria-hidden="true" />
                <span className="phone-status-icons" aria-hidden="true">
                  <svg viewBox="0 0 18 12" width="15" height="11" fill="currentColor">
                    <rect x="0" y="7" width="3" height="5" rx="1" />
                    <rect x="5" y="5" width="3" height="7" rx="1" />
                    <rect x="10" y="2.5" width="3" height="9.5" rx="1" />
                    <rect x="15" y="0" width="3" height="12" rx="1" />
                  </svg>
                  <svg
                    viewBox="0 0 16 12"
                    width="14"
                    height="11"
                    fill="none"
                    stroke="currentColor"
                    strokeWidth="1.6"
                    strokeLinecap="round"
                  >
                    <path d="M1.5 4.2a9.2 9.2 0 0 1 13 0" />
                    <path d="M4.2 6.9a5.4 5.4 0 0 1 7.6 0" />
                    <circle cx="8" cy="10" r="1.1" fill="currentColor" stroke="none" />
                  </svg>
                  <svg viewBox="0 0 26 12" width="22" height="11" fill="none">
                    <rect
                      x="0.7"
                      y="0.7"
                      width="21"
                      height="10.6"
                      rx="3"
                      stroke="currentColor"
                      strokeWidth="1.4"
                    />
                    <rect x="2.6" y="2.6" width="15" height="6.8" rx="1.6" fill="currentColor" />
                    <path d="M23.4 4.1v3.8a2 2 0 0 0 0-3.8z" fill="currentColor" />
                  </svg>
                </span>
              </div>

              {activeScreen === 'wireless' ? (
                <header className="pa-appbar">
                  <button
                    type="button"
                    className="pa-appbar-back"
                    onClick={() => setActiveScreen('devices')}
                    aria-label={copy.phone.back}
                  >
                    <AppIcon name="arrow-left" size={17} />
                  </button>
                  <span className="pa-appbar-title" translate="no">
                    {copy.wireless.title}
                  </span>
                </header>
              ) : (
                <header className="pa-header">
                  <span className="pa-brand" translate="no">
                    <img src="logo.png" alt="" width="24" height="24" />
                    <span>Drople</span>
                  </span>
                  <div className="pa-header-actions">
                    <button
                      type="button"
                      className="pa-icon-btn"
                      onClick={() => setActiveScreen('wireless')}
                      aria-label={copy.phone.openWireless}
                    >
                      <AppIcon name="wifi" size={16} />
                    </button>
                    <span className="pa-flag" aria-hidden="true" />
                    <span className="pa-avatar" aria-hidden="true">
                      <AppIcon name="person" size={15} />
                    </span>
                  </div>
                </header>
              )}

              <div className="phone-content">{renderScreenBody()}</div>

              {activeScreen !== 'wireless' && (
                <nav className="phone-tabbar" aria-label={copy.phone.navAria}>
                  {screens.map((item) => (
                    <button
                      key={item.id}
                      type="button"
                      className={`phone-tab-item ${activeScreen === item.id ? 'is-active' : ''}`}
                      onClick={() => setActiveScreen(item.id)}
                    >
                      <span className="phone-tab-icon">
                        <TabIcon id={item.id} />
                      </span>
                      <span>{item.label}</span>
                    </button>
                  ))}
                </nav>
              )}
              <div className="phone-home-indicator" aria-hidden="true" />
            </div>
          </div>
        </div>

        <div className="scan-panel" role="group" aria-label={copy.phone.scanPanelAria}>
          <div className="scan-radar" key={`scan-${scanTick}`}>
            <span className="scan-ring scan-ring--outer" aria-hidden="true" />
            <span className="scan-ring scan-ring--mid" aria-hidden="true" />
            <span className="scan-ring scan-ring--inner" aria-hidden="true" />
            <span className="scan-sweep" aria-hidden="true" />
            <span className="scan-ping" aria-hidden="true" />
            <span className="scan-ping scan-ping--delay" aria-hidden="true" />

            <div className="scan-self">
              <span className="scan-self-badge">
                <AppIcon name="phone" size={19} />
              </span>
              <span className="scan-self-name">{copy.phone.scanSelf}</span>
            </div>

            {scanNodes.map((node) => {
              const isConnected = node.id === 'linux' && peerConnected;
              const status = isConnected
                ? copy.phone.scanConnected
                : node.id === 'tablet'
                  ? copy.phone.scanStandby
                  : copy.phone.scanFound;
              return (
                <div
                  className={`scan-node scan-node--${node.spot} ${isConnected ? 'is-connected' : ''}`}
                  key={node.id}
                >
                  <span className="scan-node-badge">
                    <AppIcon name={node.kind} size={18} />
                  </span>
                  <span className="scan-node-name" translate="no">
                    {node.name}
                  </span>
                  <span className="scan-node-status">{status}</span>
                </div>
              );
            })}
          </div>
        </div>
      </div>
    </div>
  );
}
