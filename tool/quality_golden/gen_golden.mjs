// Generates test/fixtures/quality/golden.json: the reference results of Sillon's
// JavaScript engine (engine.js), which the Dart port in lib/quality must match.
//
//   node tool/quality_golden/gen_golden.mjs <path to engine.js> [media dir]
//
// - demo signals (makeDemo) -> analyze -> judge
// - a table of (declared info, measures) -> judge, to cover every verdict branch
// - when a media dir is given, the headers of its audio files (parseTrack)
//
// engine.js is the engine of the author's former app (Sillon / Danon web version).
// It is not part of this repository; this script only needs to be re-run when the
// reference behaviour is meant to change.

import { copyFileSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { tmpdir } from 'node:os';

const here = dirname(fileURLToPath(import.meta.url));
const enginePath = resolve(process.argv[2] || '');
const mediaDir = process.argv[3] ? resolve(process.argv[3]) : null;
if (!process.argv[2]) {
  console.error('usage: node gen_golden.mjs <engine.js> [media dir]');
  process.exit(2);
}
// Load engine.js as an ES module whatever the package type of its folder is.
const tmp = join(tmpdir(), `engine-golden-${process.pid}.mjs`);
copyFileSync(enginePath, tmp);
const Engine = (await import(pathToFileURL(tmp).href)).default;

const LEVEL = { unk: 'unknown' };
const CAT = { auth: 'authentic', unk: 'unknown' };

function verdictJson(v) {
  return {
    key: v.key,
    label: v.label,
    short: v.short,
    level: LEVEL[v.level] || v.level,
    cat: CAT[v.cat] || v.cat,
    score: v.score == null ? null : v.score,
    summary: v.summary,
    reasons: v.reasons,
    confidence: v.confidence,
    flags: v.flags,
    origin: v.real ? v.real.origin : null,
    srcKbps: v.real && v.real.srcKbps != null ? v.real.srcKbps : null,
  };
}

const r3 = (x) => (x == null ? null : Math.round(x * 1e4) / 1e4);

function analysisJson(a) {
  // coarse spectrogram: 12 time groups x 64 frequency groups of averaged cells
  const TG = 12, RG = 64;
  const coarse = [];
  for (let tg = 0; tg < TG; tg++) {
    const t0 = Math.floor((tg * a.T) / TG), t1 = Math.max(t0 + 1, Math.floor(((tg + 1) * a.T) / TG));
    for (let rg = 0; rg < RG; rg++) {
      const r0 = (rg * a.R) / RG, r1 = ((rg + 1) * a.R) / RG;
      let s = 0, n = 0;
      for (let t = t0; t < t1; t++) for (let r = r0; r < r1; r++) { s += a.spectro[t * a.R + r]; n++; }
      coarse.push(Math.round(s / n));
    }
  }
  return {
    v: a.v, sr: a.sr, nyq: a.nyq, seconds: a.seconds, T: a.T, R: a.R, active: a.active, insufficient: a.insufficient,
    dbMin: a.dbMin, dbMax: a.dbMax, cutoffOk: a.cutoffOk, cutoffHz: a.cutoffHz, cliffDb: a.cliffDb,
    plateauDb: a.plateauDb, aboveDb: a.aboveDb, floorDb: a.floorDb, bandwidthHz: a.bandwidthHz,
    peakDb: a.peakDb, rmsDb: a.rmsDb, crestDb: a.crestDb, dr: a.dr, clipRuns: a.clipRuns, clipPerMin: a.clipPerMin,
    monoFake: a.monoFake,
    bits: { declared: a.bits.declared, checked: a.bits.checked, unused: a.bits.unused, effective: a.bits.effective },
    avg: Array.from(a.avg, r3),
    spectroCoarse: coarse,
  };
}

// ── 1. demo signals ──
const demos = [];
for (const d of Engine.DEMOS) {
  const wav = Engine.makeDemo(d.kind).bytes;
  const dec = Engine.decodeWAV(wav);
  const a = await Engine.analyze(dec.chs, dec.sr, { declaredBits: dec.bits, isFloat: dec.float });
  const info = { container: 'WAV', codec: 'PCM', lossless: true, bitDepth: dec.bits, sampleRate: dec.sr };
  demos.push({ kind: d.kind, sr: dec.sr, bits: dec.bits, info, analysis: analysisJson(a), verdict: verdictJson(Engine.judge(info, a)) });
}

// ── 2. verdict table ──
const losslessInfos = [
  { container: 'FLAC', codec: 'FLAC', lossless: true, bitDepth: 16 },
  { container: 'FLAC', codec: 'FLAC', lossless: true, bitDepth: 24 },
  { container: 'WAV', codec: 'PCM', lossless: true, bitDepth: 24 },
  { container: 'M4A', codec: 'ALAC', lossless: true, bitDepth: 16 },
];
const lossyInfos = [
  { container: 'MP3', codec: 'MPEG-1 Layer III', lossless: false, nominalKbps: 128, vbr: false, bitrateKbps: 128.4 },
  { container: 'MP3', codec: 'MPEG-1 Layer III', lossless: false, nominalKbps: 320, vbr: false, bitrateKbps: 320.2 },
  { container: 'MP3', codec: 'MPEG-1 Layer III', lossless: false, nominalKbps: 128, vbr: true, bitrateKbps: 245.7, encoder: 'LAME3.100', lameLowpassHz: 19500 },
  { container: 'M4A', codec: 'AAC', lossless: false, bitrateKbps: 256.9 },
  { container: 'M4A', codec: 'AAC', lossless: false, bitrateKbps: 96.2 },
  { container: 'OGG', codec: 'Vorbis', lossless: false, nominalKbps: 160, bitrateKbps: 171.3 },
  { container: 'OPUS', codec: 'Opus', lossless: false, bitrateKbps: 96.4 },
  { container: 'OPUS', codec: 'Opus', lossless: false, bitrateKbps: 64 },
  { container: 'AAC', codec: 'AAC-LC (ADTS)', lossless: false },
];
const noBits = { declared: 0, checked: false, unused: 0, effective: null };
const base = (sr, over) => Object.assign({
  sr, cutoffOk: false, cutoffHz: null, cliffDb: 3, bandwidthHz: sr / 2, insufficient: false,
  bits: noBits, monoFake: false, clipPerMin: 0, clipRuns: 0,
}, over);
const analyses = [];
for (const sr of [44100, 48000, 88200, 96000, 192000]) {
  const nyq = sr / 2;
  analyses.push(base(sr, {}));
  analyses.push(base(sr, { cutoffOk: true, cutoffHz: 16000, cliffDb: 30, bandwidthHz: 16000 }));
  analyses.push(base(sr, { cutoffOk: true, cutoffHz: 19800, cliffDb: 25, bandwidthHz: 19800 }));
  analyses.push(base(sr, { cutoffOk: true, cutoffHz: 20900, cliffDb: 25, bandwidthHz: 20900 }));
  analyses.push(base(sr, { cutoffOk: true, cutoffHz: 12500, cliffDb: 40, bandwidthHz: 12500 }));
  analyses.push(base(sr, { bandwidthHz: 21000 }));
  analyses.push(base(sr, { bandwidthHz: Math.min(nyq, 38000), bits: { declared: 24, checked: true, unused: 8, effective: 16 } }));
  analyses.push(base(sr, { bandwidthHz: Math.min(nyq, 38000), bits: { declared: 24, checked: true, unused: 0, effective: 24 } }));
  analyses.push(base(sr, { bandwidthHz: Math.min(nyq, 38000), bits: { declared: 24, checked: true, unused: 2, effective: 22 } }));
  analyses.push(base(sr, { bits: { declared: 16, checked: true, unused: 1, effective: 15 } }));
}
analyses.push(base(44100, { insufficient: true }));
analyses.push(base(44100, { monoFake: true, clipPerMin: 9.5, clipRuns: 31 }));
analyses.push(base(44100, { cutoffOk: true, cutoffHz: 15800, cliffDb: 22, bandwidthHz: 15800, monoFake: true }));
const verdictCases = [];
for (const info of [...losslessInfos, ...lossyInfos]) {
  for (const a of analyses) {
    verdictCases.push({ info, analysis: a, verdict: verdictJson(Engine.judge(info, a)) });
  }
}

// ── 3. container headers of real files ──
const containers = [];
if (mediaDir) {
  for (const name of readdirSync(mediaDir).sort()) {
    if (!/\.(mp3|flac|m4a|opus|ogg|wav|aac)$/i.test(name)) continue;
    const buf = new Uint8Array(readFileSync(join(mediaDir, name)));
    const t = await Engine.parseTrack(Engine.bufferReader(buf), name);
    containers.push({
      name, container: t.container, codec: t.codec, lossless: !!t.lossless, sampleRate: t.sampleRate, channels: t.channels,
      bitDepth: t.bitDepth == null ? null : t.bitDepth, duration: t.duration == null ? null : t.duration,
      bitrateKbps: t.bitrateKbps == null ? null : t.bitrateKbps, nominalKbps: t.nominalKbps == null ? null : t.nominalKbps,
      vbr: !!t.vbr, encoder: t.encoder || null, lameLowpassHz: t.lameLowpassHz || null, size: t.size,
    });
  }
}

const out = { generatedBy: 'tool/quality_golden/gen_golden.mjs', demos, verdictCases, containers };
const outPath = resolve(here, '../../test/fixtures/quality/golden.json');
mkdirSync(dirname(outPath), { recursive: true });
writeFileSync(outPath, JSON.stringify(out));
console.log(`demos=${demos.length} verdictCases=${verdictCases.length} containers=${containers.length} -> ${outPath}`);
for (const d of demos) console.log(`  ${d.kind}: ${d.verdict.key} (${d.verdict.label}) cutoffOk=${d.analysis.cutoffOk} bw=${Math.round(d.analysis.bandwidthHz)}`);
