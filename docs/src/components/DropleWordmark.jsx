import { useEffect, useRef } from 'react';

const WORD = 'Drople';
const WORD_CHARS = WORD.split('');
const SCRAMBLE_CHARS = 'ABCDEFGHKLMNPRSTUVXYZ23456789';
const SETTLE_AT = WORD_CHARS.map((_, index) => 0.38 + index * 0.095);

export default function DropleWordmark() {
  const stackRef = useRef(null);
  const baseRef = useRef(null);
  const glowRef = useRef(null);
  const scrambleRef = useRef(null);
  const touchTimerRef = useRef(0);

  useEffect(() => {
    const stack = stackRef.current;
    const base = baseRef.current;
    const glow = glowRef.current;
    if (!stack || !base || !glow) return undefined;

    const isAndroid =
      typeof document !== 'undefined' &&
      document.documentElement.classList.contains('is-android');
    const reduceMotion =
      !isAndroid &&
      typeof window !== 'undefined' &&
      typeof window.matchMedia === 'function' &&
      window.matchMedia('(prefers-reduced-motion: reduce)').matches;

    let rafId = 0;
    let running = false;
    let startAt = 0;
    let delay = 0;
    let duration = 0;
    let lastPaint = 0;

    const writeText = (value) => {
      base.textContent = value;
      glow.textContent = value;
    };

    const renderFrame = (progress) => {
      let output = '';

      for (let index = 0; index < WORD_CHARS.length; index += 1) {
        if (progress < SETTLE_AT[index]) {
          output += SCRAMBLE_CHARS[Math.floor(Math.random() * SCRAMBLE_CHARS.length)];
        } else {
          output += WORD_CHARS[index];
        }
      }

      writeText(output);
    };

    const stop = () => {
      running = false;
      if (rafId) cancelAnimationFrame(rafId);
      rafId = 0;
    };

    const tick = (now) => {
      if (!running) return;

      if (!startAt) startAt = now;

      const elapsed = now - startAt - delay;
      if (elapsed < 0) {
        rafId = requestAnimationFrame(tick);
        return;
      }

      const progress = Math.min(elapsed / duration, 1);
      if (progress >= 1) {
        writeText(WORD);
        running = false;
        rafId = 0;
        return;
      }

      if (now - lastPaint >= 36) {
        lastPaint = now;
        const eased = progress * progress * (3 - 2 * progress);
        renderFrame(eased);
      }

      rafId = requestAnimationFrame(tick);
    };

    const run = (options = {}) => {
      if (reduceMotion) {
        writeText(WORD);
        return;
      }

      stop();
      delay = options.delay ?? 0;
      duration = options.duration ?? 900;
      startAt = 0;
      lastPaint = 0;
      running = true;
      renderFrame(0);
      rafId = requestAnimationFrame(tick);
    };

    scrambleRef.current = run;

    let observer;
    let hasPlayed = false;

    if (typeof IntersectionObserver === 'function') {
      observer = new IntersectionObserver(
        (entries) => {
          entries.forEach((entry) => {
            if (entry.isIntersecting && !hasPlayed) {
              hasPlayed = true;
              run({ duration: 980, delay: 80 });
            }
          });
        },
        { threshold: 0.35 }
      );
      observer.observe(stack);
    } else {
      run({ duration: 980 });
    }

    return () => {
      stop();
      observer?.disconnect();
      window.clearTimeout(touchTimerRef.current);
      scrambleRef.current = null;
      writeText(WORD);
    };
  }, []);

  function handlePointerMove(event) {
    if (event.pointerType === 'touch') return;
    const stack = stackRef.current;
    if (!stack) return;

    const rect = stack.getBoundingClientRect();
    stack.style.setProperty('--spot-x', `${event.clientX - rect.left}px`);
    stack.style.setProperty('--spot-y', `${event.clientY - rect.top}px`);
  }

  function handlePointerEnter(event) {
    if (event.pointerType === 'touch') return;
    stackRef.current?.classList.add('is-hovered');
    scrambleRef.current?.({ duration: 540 });
  }

  function handlePointerLeave(event) {
    if (event.pointerType === 'touch') return;
    stackRef.current?.classList.remove('is-hovered');
  }

  function handlePointerDown(event) {
    if (event.pointerType !== 'touch') return;
    const stack = stackRef.current;
    if (stack) {
      const rect = stack.getBoundingClientRect();
      stack.style.setProperty('--spot-x', `${event.clientX - rect.left}px`);
      stack.style.setProperty('--spot-y', `${event.clientY - rect.top}px`);
      stack.classList.add('is-hovered');
      window.clearTimeout(touchTimerRef.current);
      touchTimerRef.current = window.setTimeout(() => {
        stack.classList.remove('is-hovered');
      }, 700);
    }
    scrambleRef.current?.({ duration: 540 });
  }

  return (
    <div className="footer-wordmark">
      <div
        ref={stackRef}
        className="wordmark-stack"
        role="img"
        aria-label="Drople"
        onPointerMove={handlePointerMove}
        onPointerEnter={handlePointerEnter}
        onPointerLeave={handlePointerLeave}
        onPointerDown={handlePointerDown}
      >
        <span className="wordmark-ghost" aria-hidden="true">
          {WORD}
        </span>
        <span ref={baseRef} className="wordmark-text" aria-hidden="true">
          {WORD}
        </span>
        <span ref={glowRef} className="wordmark-glow" aria-hidden="true">
          {WORD}
        </span>
      </div>
    </div>
  );
}
