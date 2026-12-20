import { useEffect, useState } from 'react';

const GLYPHS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789#@$%&*';

const CYCLE_ITEMS = [
  { text: 'Linux', prefix: 'for' },
  { text: 'Rust', prefix: 'with' },
  { text: 'Windows', prefix: 'for' },
  { text: 'Flutter', prefix: 'with' },
  { text: 'Android', prefix: 'for' },
  { text: 'SQLite', prefix: 'with' },
];

export default function CipherText() {
  const [itemIndex, setItemIndex] = useState(0);
  const [display, setDisplay] = useState(CYCLE_ITEMS[0].text);
  const [scrambling, setScrambling] = useState(false);

  const target = CYCLE_ITEMS[itemIndex].text;
  const prefix = CYCLE_ITEMS[itemIndex].prefix;
  const previousPrefix =
    itemIndex === 0 ? null : CYCLE_ITEMS[itemIndex - 1].prefix;

  useEffect(() => {
    const isAndroid =
      typeof document !== 'undefined' &&
      document.documentElement.classList.contains('is-android');
    const reduced =
      !isAndroid &&
      typeof window !== 'undefined' &&
      window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;

    if (reduced) {
      setDisplay(target);
      setScrambling(false);
      const timer = window.setTimeout(() => {
        setItemIndex((prev) => (prev + 1) % CYCLE_ITEMS.length);
      }, 2200);
      return () => window.clearTimeout(timer);
    }

    let step = 0;
    const totalSteps = target.length * 3 + 4;
    setScrambling(true);

    const scrambleTimer = window.setInterval(() => {
      step += 1;
      const lockedCount = Math.floor((step / totalSteps) * target.length);
      let next = '';
      for (let i = 0; i < target.length; i += 1) {
        if (i < lockedCount) {
          next += target[i];
        } else {
          next += GLYPHS[Math.floor(Math.random() * GLYPHS.length)];
        }
      }
      setDisplay(next);

      if (step >= totalSteps) {
        window.clearInterval(scrambleTimer);
        setDisplay(target);
        setScrambling(false);
      }
    }, 32);

    const holdTimer = window.setTimeout(() => {
      setItemIndex((prev) => (prev + 1) % CYCLE_ITEMS.length);
    }, 2300);

    return () => {
      window.clearInterval(scrambleTimer);
      window.clearTimeout(holdTimer);
    };
  }, [itemIndex, target]);

  return (
    <div
      className="cipher-line"
      aria-label={`${prefix} ${target}`}
      translate="no"
    >
      <span className="cipher-prefix" aria-hidden="true">
        {previousPrefix && previousPrefix !== prefix ? (
          <span
            key={`out-${itemIndex}`}
            className="cipher-prefix-word is-out"
          >
            {previousPrefix}
          </span>
        ) : null}
        <span
          key={`in-${itemIndex}`}
          className="cipher-prefix-word is-in"
        >
          {prefix}
        </span>
      </span>
      <span
        className={`cipher-display ${scrambling ? 'is-scrambling' : ''}`}
        aria-hidden="true"
      >
        {display}
      </span>
    </div>
  );
}
