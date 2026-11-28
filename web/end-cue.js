'use strict';

const endCuePreference = document.getElementById('endCue');
try { endCuePreference.checked = localStorage.getItem('resonance.endCue') === 'on'; } catch {}
endCuePreference.addEventListener('change', () => {
  try { localStorage.setItem('resonance.endCue', endCuePreference.checked ? 'on' : 'off'); } catch {}
});

let endingAudio = null;

function clearPracticeEndCue() {
  const context = endingAudio;
  endingAudio = null;
  if (context && context.state !== 'closed') context.close().catch(() => {});
}

function preparePracticeEndCue() {
  const AudioEngine = window.AudioContext || window.webkitAudioContext;
  if (!endCuePreference.checked || !AudioEngine) return;
  // Unlock audio from the Start gesture, including on mobile browsers.
  try {
    endingAudio = new AudioEngine();
    const context = endingAudio;
    Promise.all([context.resume(), loadSound('bells')]).catch(() => {
      if (endingAudio === context) clearPracticeEndCue();
    });
  } catch { clearPracticeEndCue(); }
}

function playPracticeEndCue() {
  const context = endingAudio;
  if (!context || context.state !== 'running' || !soundSamples.has('bells')) {
    clearPracticeEndCue();
    return;
  }
  const recording = ambience('bells');
  const count = Math.min(recording.length, audioHz * 2);
  const bell = context.createBuffer(1, count, audioHz);
  const samples = bell.getChannelData(0);
  for (let i = 0; i < count; i++) {
    samples[i] = .48 * recording[i] / 32768 * playbackGain(i, count);
  }
  const strike = context.createBufferSource();
  strike.buffer = bell;
  strike.connect(context.destination);
  strike.onended = () => {
    if (endingAudio === context) clearPracticeEndCue();
  };
  strike.start();
}
