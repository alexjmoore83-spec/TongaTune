import sys, time
import ctranslate2, sentencepiece as spm
mid='.cache-hf/madlad-ct2'
sp=spm.SentencePieceProcessor(model_file=mid+'/spiece.model')
tr=ctranslate2.Translator(mid, device='mps', compute_type='int8', intra_threads=8, inter_threads=1)
sents=sys.argv[1:]
src=['<2to> '+s for s in sents]
toks=[sp.encode(x, out_type=str) for x in src]
t=time.time()
res=tr.translate_batch(toks, target_prefix=[['<2en>']]*len(toks), beam_size=5, max_decoding_length=256, repetition_penalty=1.1)
for s,r in zip(sents,res):
    h=r.hypotheses[0]
    if h and h[0]=='<2en>': h=h[1:]
    print('TO:',s)
    print('EN:',sp.decode(h))
    print()
print('time', round(time.time()-t,2))
