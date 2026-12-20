import { useEffect, useRef, useState } from 'react';

const COMMANDS = [
  {
    id: 'about',
    command: 'cat ./drople/about.txt',
    render: (about) => (
      <p className="about-term-output about-term-summary lang-copy">{about.lead}</p>
    ),
  },
  {
    id: 'features',
    command: 'drople features --list',
    render: (about) => (
      <div className="about-term-output lang-copy">
        <ul className="about-term-list">
          {about.features.map((item, index) => (
            <li key={item}>
              <span className="about-term-index" aria-hidden="true">
                {String(index + 1).padStart(2, '0')}
              </span>
              <span>{item}</span>
            </li>
          ))}
        </ul>
      </div>
    ),
  },
  {
    id: 'security',
    command: 'drople security --list',
    render: (about) => (
      <div className="about-term-output lang-copy">
        <ul className="about-term-list">
          {about.security.map((item, index) => (
            <li key={item}>
              <span className="about-term-index" aria-hidden="true">
                {String(index + 1).padStart(2, '0')}
              </span>
              <span>{item}</span>
            </li>
          ))}
        </ul>
      </div>
    ),
  },
];

export default function AboutTerminal({ t }) {
  const [step, setStep] = useState(0);
  const [draft, setDraft] = useState(COMMANDS[0].command);
  const [executed, setExecuted] = useState([]);
  const activeRef = useRef(null);
  const shouldFocusNext = useRef(false);
  const isComplete = step >= COMMANDS.length;

  useEffect(() => {
    if (!shouldFocusNext.current) return;
    shouldFocusNext.current = false;

    const input = activeRef.current;
    if (!input) return;
    input.focus({ preventScroll: true });
    const end = input.value.length;
    input.setSelectionRange(end, end);
  }, [step]);

  const runNext = () => {
    if (isComplete) return;
    const current = COMMANDS[step];
    const next = step + 1;
    shouldFocusNext.current = next < COMMANDS.length;
    setExecuted((previous) => [...previous, draft.trim() || current.command]);
    setDraft(COMMANDS[next]?.command ?? '');
    setStep(next);
  };

  const handleInputKeyDown = (event) => {
    if (event.nativeEvent.isComposing) return;
    if (event.key !== 'Enter' || event.repeat) return;
    event.preventDefault();
    runNext();
  };

  return (
    <div className="about-terminal">
      <div className="about-term-bar" aria-hidden="true">
        <span className="about-term-dots">
          <i />
          <i />
          <i />
        </span>
        <span className="about-term-path">visitor@drople: ~/about</span>
        <span className="about-term-flag">utf-8</span>
      </div>

      <div className="about-term-body">
        {COMMANDS.map(({ id, command, render }, index) => {
          const isDone = index < step;
          const isActive = index === step;
          const outputId = `about-output-${id}`;
          const inputId = `about-input-${id}`;

          return (
            <div
              className={`about-term-block${isDone ? ' is-done' : isActive ? ' is-active' : ' is-pending'}`}
              key={id}
            >
              {isActive ? (
                <div className="about-term-cmd about-term-input-row">
                  <label
                    className="about-term-prompt"
                    htmlFor={inputId}
                    aria-hidden="true"
                  >
                    $
                  </label>
                  <input
                    id={inputId}
                    ref={activeRef}
                    className="about-term-input"
                    type="text"
                    value={draft}
                    onChange={(event) => setDraft(event.target.value)}
                    inputMode="text"
                    enterKeyHint="go"
                    autoComplete="off"
                    autoCapitalize="off"
                    autoCorrect="off"
                    spellCheck={false}
                    aria-label={command}
                    aria-keyshortcuts="Enter"
                    onKeyDown={handleInputKeyDown}
                  />
                  <button
                    type="button"
                    className="about-term-enter-hint"
                    onClick={runNext}
                    aria-label={t.about.runAria}
                  >
                    <span className="about-term-enter-prefix">{t.about.runPrefix}</span>
                    {t.about.runKey}
                  </button>
                </div>
              ) : (
                <p className="about-term-cmd" aria-hidden={!isDone}>
                  <span className="about-term-prompt" aria-hidden="true">
                    $
                  </span>
                  <span>{isDone ? (executed[index] ?? command) : command}</span>
                </p>
              )}

              <div
                className={`about-term-reveal${isDone ? ' is-open' : ''}`}
                id={outputId}
                aria-hidden={!isDone}
              >
                <div className="about-term-reveal-inner">{render(t.about)}</div>
              </div>
            </div>
          );
        })}

        {isComplete ? (
          <p className="about-term-cmd about-term-cmd--last" aria-hidden="true">
            <span className="about-term-prompt">$</span>
            <span className="about-term-caret" />
          </p>
        ) : null}
      </div>
    </div>
  );
}
