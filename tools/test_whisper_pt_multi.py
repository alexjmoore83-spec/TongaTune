import sys, time, os, subprocess
import numpy as np, torch
from transformers import pipeline
os.environ.setdefault('HF_HOME', './.cache-py')
model_id = sys.argv[1]
asr = pipeline('automatic-speech-recognition', model=model_id, device='mps', dtype=torch.float32)
for audio_path in sys.argv[2:]:
    raw = subprocess.check_output(['ffmpeg','-v','error','-i',audio_path,'-f','f32le','-ac','1','-ar','16000','-'])
    audio = np.frombuffer(raw, dtype=np.float32)
    t1=time.time()
    out = asr({'raw': audio, 'sampling_rate': 16000}, return_timestamps=False, generate_kwargs={'task':'transcribe'})
    print(f'{audio_path} ({len(audio)/16000:.1f}s) -> {round(time.time()-t1,1)}s')
    print(' ', out['text'][:600])
