import os, sys, time, subprocess
import numpy as np, torch
from transformers import pipeline
os.environ.setdefault('HF_HOME', './.cache-py')
mid = sys.argv[1]
path = sys.argv[2]
lang = sys.argv[3] if len(sys.argv) > 3 else None
asr = pipeline('automatic-speech-recognition', model=mid, device='mps', dtype=torch.float32)
raw = subprocess.check_output(['ffmpeg','-v','error','-i',path,'-f','f32le','-ac','1','-ar','16000','-'])
audio = np.frombuffer(raw, dtype=np.float32)
kw = {'task':'transcribe'}
if lang: kw['language']=lang
t=time.time()
try:
    out = asr({'raw': audio, 'sampling_rate': 16000}, return_timestamps=False, generate_kwargs=kw)
except Exception as e:
    print('ERR', type(e).__name__, str(e)[:300]); sys.exit(1)
print('time', round(time.time()-t,1), 's ->', out['text'][:1500])
