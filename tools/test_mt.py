import os, sys, time
import torch
from transformers import MarianTokenizer, MarianMTModel
os.environ.setdefault('HF_HOME', './.cache-py')
mid='Helsinki-NLP/opus-mt-to-en'
tok=MarianTokenizer.from_pretrained(mid)
model=MarianMTModel.from_pretrained(mid).to('mps').eval()
for s in sys.argv[1:]:
    inputs=tok(s, return_tensors='pt', truncation=True, max_length=256).to('mps')
    with torch.no_grad():
        out=model.generate(**inputs, max_new_tokens=200, num_beams=4)
    print('TO :', s)
    print('EN :', tok.decode(out[0], skip_special_tokens=True))
    print()
