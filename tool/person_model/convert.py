import sys, struct, numpy as np, flatbuffers
from ai_edge_litert import schema_py_generated as fb
src, dst = sys.argv[1:]
m = fb.ModelT.InitFromObj(fb.Model.GetRootAsModel(open(src,'rb').read(),0))
g = m.subgraphs[0]
print('in', [(g.tensors[i].name,g.tensors[i].shape,g.tensors[i].type) for i in g.inputs]); print('out',[(g.tensors[i].name,g.tensors[i].shape) for i in g.outputs])
names={v:k for k,v in vars(fb.BuiltinOperator).items() if isinstance(v,int)}
from collections import Counter
print(Counter((names[m.operatorCodes[o.opcodeIndex].builtinCode], m.operatorCodes[o.opcodeIndex].customCode) for o in g.operators))
code = fb.OperatorCodeT(); code.builtinCode=fb.BuiltinOperator.TRANSPOSE_CONV; code.deprecatedBuiltinCode=fb.BuiltinOperator.TRANSPOSE_CONV; code.version=3
m.operatorCodes.append(code); new=len(m.operatorCodes)-1
for o in g.operators:
    c=m.operatorCodes[o.opcodeIndex]
    if not c.customCode: continue
    assert c.customCode==b'Convolution2DTransposeBias'
    pad,sw,sh=struct.unpack('<iii',bytes(o.customOptions)[:12])
    x,w,b=o.inputs; out=g.tensors[o.outputs[0]]
    print('custom',pad,sw,sh,g.tensors[x].shape,g.tensors[w].shape,g.tensors[b].shape,out.shape)
    buf=fb.BufferT(); buf.data=np.frombuffer(np.array(out.shape,dtype='<i4').tobytes(),dtype=np.uint8); m.buffers.append(buf)
    t=fb.TensorT(); t.name=(out.name.decode()+'_shape').encode(); t.shape=np.array([4],dtype=np.int32); t.type=fb.TensorType.INT32; t.buffer=len(m.buffers)-1
    g.tensors.append(t)
    o.opcodeIndex=new; o.inputs=[len(g.tensors)-1,w,x,b]; o.customOptions=None
    opt=fb.TransposeConvOptionsT(); opt.padding={1:fb.Padding.SAME,2:fb.Padding.VALID}[pad]; opt.strideW=sw; opt.strideH=sh
    o.builtinOptionsType=fb.BuiltinOptions.TransposeConvOptions; o.builtinOptions=opt
b=flatbuffers.Builder(0); b.Finish(m.Pack(b),b'TFL3'); open(dst,'wb').write(b.Output())
