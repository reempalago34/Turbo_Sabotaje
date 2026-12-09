
import json, struct, os
pairs = {
 'rx8_final':'CaarPaint','supra':'PaintTNR','challenger':'Paint_Material','eclipse':'Paint_Material',
 'corvette':'Paint_Material','camaro':'Paint_Material','porsche':'beat1Mtl','m4':'PaintTNR_Material',
 'viper':'Dodge_Viper_GTS','gtr':'nismo_gtr_paint'}
for f, tok in pairs.items():
    p = 'models/converted/%s.glb' % f
    d = open(p,'rb').read(); off=12
    cl,_ = struct.unpack('<II', d[off:off+8]); off+=8
    j = json.loads(d[off:off+cl])
    hit=[]
    for m in j.get('materials',[]):
        n = m.get('name','')
        if tok.lower() in n.lower():
            pbr = m.get('pbrMetallicRoughness',{})
            tex = 'TEXTURE' if 'baseColorTexture' in pbr else 'flat'
            bc = pbr.get('baseColorFactor',[1,1,1,1])
            hit.append('%s [%s] base=%s' % (n, tex, [round(v,2) for v in bc[:3]]))
    print('%-12s tok=%-18s %s' % (f, tok, hit if hit else '*** NO MATCH ***'))
