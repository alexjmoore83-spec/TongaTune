import os, sys, time, subprocess
import numpy as np, torch
from transformers import pipeline
os.environ.setdefault('HF_HOME', './.cache-py')
asr = pipeline('automatic-speech-recognition', model='simzacademy/whisper-small-tonga', device='mps', dtype=torch.float32)
path='samples/radio_55_85.wav'
raw = subprocess.check_output(['ffmpeg','-v','error','-i',path,'-f','f32le','-ac','1','-ar','16000','-'])
audio = np.frombuffer(raw, dtype=np.float32)
for lang in ['haw','en','mi']:
    try:
        t=time.time()
        out = asr({'raw': audio, 'sampling_rate': 16000}, return_timestamps=False, generate_kwargs={'task':'transcribe','language':lang})
        print(lang, round(time.time()-t,1), 's ->', out['text'][:350])
    except Exception as e:
        print(lang, 'ERR', type(e).__name__, str(e)[:200])
