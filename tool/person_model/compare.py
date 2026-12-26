import sys, numpy as np, mediapipe as mp
from ai_edge_litert.interpreter import Interpreter
from mediapipe.tasks import python as t; from mediapipe.tasks.python import vision as v
from PIL import Image, ImageDraw
src,dst=sys.argv[1:]
i=Interpreter(dst); i.allocate_tensors(); I=i.get_input_details()[0]; O=i.get_output_details()[0]; print(I['shape'],I['dtype'],O['shape'])
rng=np.random.default_rng(1)
def person():
    im=Image.new('RGB',(256,256),(120,160,200)); d=ImageDraw.Draw(im)
    d.ellipse((60,130,196,330),fill=(60,60,110)); d.rectangle((112,110,144,150),fill=(205,160,130)); d.ellipse((92,40,164,130),fill=(215,170,140)); d.chord((90,34,166,110),180,360,fill=(50,35,25))
    for x in (113,137): d.ellipse((x,78,x+8,84),fill=(30,30,30))
    d.arc((112,92,144,116),20,160,fill=(150,60,60),width=3); return np.array(im)
tests={'person':person(),'noise':rng.integers(0,256,(256,256,3),dtype=np.uint8),'grey':np.full((256,256,3),128,np.uint8)}
seg=v.ImageSegmenter.create_from_options(v.ImageSegmenterOptions(base_options=t.BaseOptions(model_asset_path=src),output_confidence_masks=True,output_category_mask=False))
for n,a in tests.items():
    r=seg.segment(mp.Image(image_format=mp.ImageFormat.SRGB,data=a)); want=np.squeeze(r.confidence_masks[0].numpy_view())
    i.set_tensor(I['index'],(a[None]/255).astype(np.float32)); i.invoke(); got=np.squeeze(i.get_tensor(O['index']))
    print(n,'max diff',float(abs(want-got).max()),'mean',float(want.mean()),float(got.mean()),'middle',float(got[180,128]),'corner',float(got[5,5]))
