// Runs Sillon's JavaScript engine on the WAV files that mpv_decode_probe.dart decoded,
// and prints one JSON line per file with the same fields as the Dart probe, so the two
// can be compared on real audio.
//
//   node tool/quality_golden/mpv_js_compare.mjs <engine.js> <decoded dir> <media dir>

import { copyFileSync, readFileSync, readdirSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { tmpdir } from 'node:os';

const [enginePath, decodedDir, mediaDir] = process.argv.slice(2).map((p) => resolve(p));
const tmp = join(tmpdir(), `engine-compare-${process.pid}.mjs`);
copyFileSync(enginePath, tmp);
const Engine = (await import(pathToFileURL(tmp).href)).default;

for (const f of readdirSync(decodedDir).filter((n) => n.endsWith('.wav')).sort()) {
  const name = f.replace(/\.wav$/, '');
  const src = new Uint8Array(readFileSync(join(mediaDir, name)));
  const info = await Engine.parseTrack(Engine.bufferReader(src), name);
  const wav = Engine.decodeWAV(new Uint8Array(readFileSync(join(decodedDir, f))));
  const chs = info.channels === 1 ? [wav.chs[0]] : wav.chs.slice(0, 2);
  const a = await Engine.analyze(chs, wav.sr, { declaredBits: info.lossless ? info.bitDepth : 0, isFloat: !!info.float });
  const v = Engine.judge(info, a);
  console.log('JSON:' + JSON.stringify({
    name, key: v.key, label: v.label, cutoffHz: a.cutoffHz, bandwidthHz: a.bandwidthHz, cliffDb: a.cliffDb,
    peakDb: a.peakDb, rmsDb: a.rmsDb, dr: a.dr, clipRuns: a.clipRuns, active: a.active, confidence: v.confidence, score: v.score,
  }));
}
