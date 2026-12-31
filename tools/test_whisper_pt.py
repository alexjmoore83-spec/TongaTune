import sys, time, os
import numpy as np, torch
from transformers import pipeline
os.environ.setdefault('HF_HOME', './.cache-py')
audio_path = sys.argv[1] if len(sys.argv)>1 else 'samples/radio_25s.wav'
model_id = sys.argv[2] if len(sys.argv)>2 else 'simzacademy/whisper-small-tonga'
import scipy.io.wavfile as wav
# read via ffmpeg to float32
import subprocess
raw = subprocess.check_output(['ffmpeg','-v','error','-i',audio_path,'-f','f32le','-ac','1','-ar','16000','-'])
audio = np.frombuffer(raw, dtype=np.float32)
print('audio', len(audio)/16000, 's')
t0=time.time()
asr = pipeline('automatic-speech-recognition', model=model_id, device='mps', dtype=torch.float32)
print('loaded', time.time()-t0)
for kwargs in [dict()]:
    t1=time.time()
    out = asr({'raw': audio, 'sampling_rate': 16000}, return_timestamps=False, chunk_length_s=25, stride_length_s=5, generate_kwargs={'task':'transcribe'})
    print('infer', round(time.time()-t1,1), 's')
    print(out)
