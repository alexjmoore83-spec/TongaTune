import { pipeline, env } from '@huggingface/transformers';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';

const file = process.argv[2] || 'samples/tonga_sample.wav';
const modelId = process.argv[3] || 'onnx-community/whisper-small-tonga-ONNX';
const dtype = process.argv[4] || 'q4';
env.cacheDir = './.cache';

// resample to 16k mono f32
const raw = execFileSync('ffmpeg', ['-v','error','-i', file, '-f','f32le','-ac','1','-ar','16000','-'], { maxBuffer: 64*1024*1024 });
const audio = new Float32Array(raw.buffer, raw.byteOffset, raw.byteLength/4);
console.log(`audio ${file}: ${audio.length} samples (${(audio.length/16000).toFixed(1)}s)`);
const t0 = Date.now();
const transcriber = await pipeline('automatic-speech-recognition', modelId, {
  dtype,
  device: 'cpu',
  progress_callback: (p) => { if (p.status === 'download' && p.file && p.file.endsWith('.onnx')) console.log('dl', p.file, p.progress?.toFixed?.(0)); },
});
console.log('model loaded in', ((Date.now()-t0)/1000).toFixed(1), 's');
const t1 = Date.now();
const out = await transcriber(audio, { task: 'transcribe', return_timestamps: false, chunk_length_s: 30, stride_length_s: 5 });
console.log('inference', ((Date.now()-t1)/1000).toFixed(1), 's');
console.log(JSON.stringify(out));
