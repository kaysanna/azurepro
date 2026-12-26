from pathlib import Path
import struct,json,mmap,bisect
import argparse,sys,hashlib,re,collections
parser=argparse.ArgumentParser(description='Reconstruct JP protobuf schema from decoded v31 metadata and matching GameAssembly.dll')
parser.add_argument('metadata',type=Path)
parser.add_argument('binary',type=Path)
parser.add_argument('--output',type=Path,default=Path(__file__).resolve().parent)
parser.add_argument('--legacy-schema-dir',type=Path,default=Path(__file__).resolve().parent.parent/'pb',help='Reuse CB2 enum labels only when normalized spelling and value both match')
args=parser.parse_args()
ROOT=args.output.resolve();ROOT.mkdir(parents=True,exist_ok=True)
class JPMetadata:
 def __init__(self):
  self.meta=args.metadata.read_bytes();assert struct.unpack_from('<II',self.meta)==(0xfab11baf,31)
  self.nativefile=args.binary.open('rb');self.native=mmap.mmap(self.nativefile.fileno(),0,access=mmap.ACCESS_READ)
  self.sections=[struct.unpack_from('<II',self.meta,8+i*8) for i in range(31)]
  pe=struct.unpack_from('<I',self.native,0x3c)[0];assert self.native[pe:pe+4]==b'PE\0\0';optional=pe+24;self.base=struct.unpack_from('<Q',self.native,optional+24)[0];start=optional+struct.unpack_from('<H',self.native,pe+20)[0];sections=[]
  for i in range(struct.unpack_from('<H',self.native,pe+6)[0]):
   p=start+i*40;vs,rva,size,offset=struct.unpack_from('<IIII',self.native,p+8);sections.append(dict(rva=hex(rva),size=size,offset=offset))
  self.layout={'sections':sections}
  self.types=[]
  for i in range(self.sections[19][1]//88):
   p=self.sections[19][0]+i*88
   self.types.append(dict(index=i,name=self.string(self.i32(self.meta,p)),namespace=self.string(self.i32(self.meta,p+4)),field_start=self.i32(self.meta,p+32),method_start=self.i32(self.meta,p+36),method_count=self.u16(self.meta,p+64),field_count=self.u16(self.meta,p+68)))
  self.images=[]
  for i in range(self.sections[20][1]//40):
   p=self.sections[20][0]+i*40;start=self.i32(self.meta,p+8);count=self.u32(self.meta,p+12)
   self.images.append(dict(index=i,name=self.string(self.i32(self.meta,p)),type_start=start,type_count=count,methods=sum(t['method_count'] for t in self.types[start:start+count])))
  self.modules={}
 @staticmethod
 def i32(b,o):return struct.unpack_from('<i',b,o)[0]
 @staticmethod
 def u16(b,o):return struct.unpack_from('<H',b,o)[0]
 @staticmethod
 def u32(b,o):return struct.unpack_from('<I',b,o)[0]
 @staticmethod
 def u64(b,o):return struct.unpack_from('<Q',b,o)[0]
 def string(self,i):
  at=self.sections[2][0]+i;return self.meta[at:self.meta.index(b'\0',at)].decode('utf-8')
 def fileoff(self,address):
  r=address-self.base
  for s in self.layout['sections']:
   a=int(s['rva'],16)
   if a<=r<a+s['size']:return s['offset']+r-a
  raise ValueError(hex(address))
 def virtual(self,offset):
  for s in self.layout['sections']:
   if s['offset']<=offset<s['offset']+s['size']:return self.base+int(s['rva'],16)+offset-s['offset']
  raise ValueError(offset)
 def image(self,t):return next(im for im in self.images if im['type_start']<=t['index']<im['type_start']+im['type_count'])
 def module(self,image):
  if image['index'] in self.modules:return self.modules[image['index']]
  name=(image['name']+'\0').encode();candidates=[];at=self.native.find(name)
  while at!=-1:
   pointer=struct.pack('<Q',self.virtual(at));q=self.native.find(pointer)
   while q!=-1:
    if q%8==0 and self.u32(self.native,q+8)==image['methods']:
     try:
      ptr=self.u64(self.native,q+16);self.fileoff(ptr+8*(image['methods']-1));candidates.append((self.virtual(q),ptr))
     except ValueError:pass
    q=self.native.find(pointer,q+1)
   at=self.native.find(name,at+1)
  if len(candidates)!=1:raise ValueError(('module ambiguity',image,candidates))
  self.modules[image['index']]=candidates[0];return candidates[0]
 def methods(self,t,addresses=False):
  out=[]
  for i in range(t['method_start'],t['method_start']+t['method_count']):
   p=self.sections[5][0]+i*36;row=dict(index=i,name=self.string(self.i32(self.meta,p)),token=self.u32(self.meta,p+24),parameter_count=self.u16(self.meta,p+34),flags=self.u16(self.meta,p+28))
   if addresses:
    im=self.image(t);_,ptrs=self.module(im);slot=(row['token']&0xffffff)-1;addr=self.u64(self.native,self.fileoff(ptrs+slot*8));row['rva']=hex(addr-self.base) if addr else None;row['prefix32']=self.native[self.fileoff(addr):self.fileoff(addr)+32].hex() if addr else None
   out.append(row)
  return out
 def fields(self,t):
  out=[]
  for i in range(t['field_start'],t['field_start']+t['field_count']):
   p=self.sections[11][0]+i*12;out.append(dict(index=i,name=self.string(self.i32(self.meta,p)),type_index=self.i32(self.meta,p+4),token=self.u32(self.meta,p+8)))
  return out

m=JPMetadata();assert hashlib.sha256(m.meta).hexdigest()=='423a8bbd21eabf0e4ca8ee1951728e1a034f382a87fc6fb39c62f44dc81b2f26','Unexpected metadata';assert hashlib.sha256(m.native).hexdigest()=='8d300e0258f1140a1197f939463ba47db4e4a1d2ce7290179814aa2e4d8dbef8','Unexpected binary';TYPE_ARRAY=0x18f925df0;TYPE_COUNT=162912
prim={1:'void',2:'bool',3:'char',4:'sbyte',5:'byte',6:'short',7:'ushort',8:'int',9:'uint',10:'long',11:'ulong',12:'float',13:'double',14:'string',28:'object'}
def typ(ptr):
 q=m.fileoff(ptr);data,bits=struct.unpack_from('<QI',m.native,q);code=(bits>>16)&255
 if code in prim:return {'kind':'primitive','name':prim[code]}
 if code in [17,18]:
  t=m.types[data];return {'kind':'valuetype' if code==17 else 'class','name':t['namespace']+'.'+t['name'],'type_index':data}
 if code==29:return {'kind':'array','element':typ(data)}
 if code==21:
  q=m.fileoff(data);tp,inst=struct.unpack_from('<QQ',m.native,q);q=m.fileoff(inst);count=m.u32(m.native,q);args=m.u64(m.native,q+8)
  return {'kind':'generic','definition':typ(tp),'args':[typ(m.u64(m.native,m.fileoff(args+j*8))) for j in range(count)]}
 return {'kind':'unknown','code':code,'data':hex(data)}
def fieldtype(index):return typ(m.u64(m.native,m.fileoff(TYPE_ARRAY+index*8)))
class Reader:
 def __init__(self,data):self.d=data;self.p=0
 def raw(self,n):v=self.d[self.p:self.p+n];assert len(v)==n;self.p+=n;return v
 def uint(self):
  v=self.raw(1)[0]
  if v<0x80:return v
  if v<0xc0:return ((v&0x3f)<<8)|self.raw(1)[0]
  if v<0xe0:return ((v&0x1f)<<24)|int.from_bytes(self.raw(3),'big')
  if v==0xf0:return int.from_bytes(self.raw(4),'little')
  if v==0xfe:return 0xfffffffe
  if v==0xff:return 0xffffffff
  raise ValueError(('compressed',hex(v),self.p))
 def sint(self):
  u=self.uint();return (u>>1)^-(u&1)
 def value(self):
  t=self.raw(1)[0]
  if t==2:return bool(self.raw(1)[0])
  if t in [4,5]:return int.from_bytes(self.raw(1),'little',signed=t==4)
  if t in [3,6,7]:return int.from_bytes(self.raw(2),'little',signed=t==6)
  if t==8:return self.sint()
  if t==9:return self.uint()
  if t==10:return int.from_bytes(self.raw(8),'little',signed=True)
  if t==11:return int.from_bytes(self.raw(8),'little')
  if t==12:return struct.unpack('<f',self.raw(4))[0]
  if t==13:return struct.unpack('<d',self.raw(8))[0]
  if t==14:
   length=self.sint();return None if length<0 else self.raw(length).decode('utf-8')
  if t==0x55:
   ti=self.uint();return {'enum_type':ti,'value':self.sint()}
  if t==0x50:return {'type':self.uint()}
  if t==0xff:return None
  raise ValueError(('type',hex(t),self.p))
def attr(raw):
 r=Reader(raw);count=r.uint();ctors=[int.from_bytes(r.raw(4),'little') for _ in range(count)];out=[]
 for ctor in ctors:
  q=m.sections[5][0]+ctor*36;owner=m.types[m.i32(m.meta,q+4)];name=owner['namespace']+'.'+owner['name'];argc,fc,pc=r.uint(),r.uint(),r.uint();args=[r.value() for _ in range(argc)];fields=[];props=[]
  for _ in range(fc):v=r.value();member=r.sint();fields.append((member,v))
  for _ in range(pc):v=r.value();member=r.sint();props.append((member,v))
  out.append({'name':name,'args':args,'fields':fields,'props':props})
 if r.p!=len(raw):raise ValueError(('trailing',r.p,len(raw)))
 return out
def attrranges(image):
 p=m.sections[20][0]+image['index']*40;start,count=struct.unpack_from('<II',m.meta,p+32);out={}
 for n in range(start,start+count):
  token,at=struct.unpack_from('<II',m.meta,m.sections[25][0]+n*8);end=m.u32(m.meta,m.sections[25][0]+(n+1)*8+4);out[token]=m.meta[m.sections[24][0]+at:m.sections[24][0]+end]
 return out
attrs=attrranges(m.images[2]);rows=[];errors=[]
for t in m.types[29888:32022]:
 p=m.sections[19][0]+t['index']*88;ps=m.i32(m.meta,p+44);pc=m.u16(m.meta,p+66);fields=m.fields(t);lookup={f['name'].replace('__pbn__',''):f for f in fields};lookup.update({f['name'].removeprefix('<').removesuffix('>k__BackingField'):f for f in fields if f['name'].startswith('<')})
 props=[]
 for n in range(ps,ps+pc):
  q=m.sections[4][0]+20*n;name=m.string(m.i32(m.meta,q));token=m.u32(m.meta,q+16);raw=attrs.get(token)
  if not raw:continue
  try:a=attr(raw)
  except Exception as ex:errors.append({'type':t['name'],'property':name,'error':str(ex),'raw':raw.hex()});continue
  pm=next((v for v in a if v['name']=='ProtoBuf.ProtoMemberAttribute'),None)
  if not pm:continue
  if name not in lookup:errors.append({'type':t['name'],'property':name,'error':'backing field missing'});continue
  named=dict(pm['props']);wire_name=named.get(0,name)
  props.append({'property':name,'name':wire_name,'tag':pm['args'][0],'type':fieldtype(lookup[name]['type_index']),'required':named.get(3,False),'packed':named.get(4,False),'data_format':named.get(1),'attribute':pm})
 if props:rows.append({'type':t,'properties':props})

defaults={}
for p in range(m.sections[7][0],sum(m.sections[7]),12):
 fi,ty,di=struct.unpack_from('<iii',m.meta,p);defaults[fi]=(ty,di)
enums=[]
for t in m.types[29888:32022]:
 fs=m.fields(t)
 if not fs or fs[0]['name']!='value__':continue
 vals=[]
 for f in fs[1:]:
  ty,at=defaults[f['index']];r=Reader(m.meta[m.sections[8][0]+at:]);val=r.sint();vals.append({'name':f['name'],'value':val})
 enums.append({'type':t,'values':vals})

cmd=next(e for e in enums if e['type']['name']=='CSProtoIDType')
byidx={r['type']['index']:r for r in rows}
for t in m.types[29888:32022]:
 if t['index'] not in byidx and any(f['name']=='__pbn__extensionData' for f in m.fields(t)):byidx[t['index']]={'type':t,'properties':[]}
rows=list(byidx.values());alltypes={r['type']['index']:r['type'] for r in rows+enums};counts=collections.Counter(t['name'] for t in alltypes.values());names={}
for index,t in alltypes.items():
 name=t['name']
 if counts[name]>1:
  p=m.sections[19][0]+index*88;decl=m.i32(m.meta,p+12)
  prefix=fieldtype(decl).get('name','').split('.')[-1] if decl>=0 else t['namespace'].split('.')[-1]
  name=prefix+'_'+name
 name=re.sub(r'\W','_',name)
 if name in names.values():name+='_'+str(index)
 names[index]=name
primitive={'bool':'bool','sbyte':'int32','byte':'uint32','short':'int32','ushort':'uint32','int':'int32','uint':'uint32','long':'int64','ulong':'uint64','float':'float','double':'double','string':'string','char':'uint32'}
def proto_type(t):
 if t['kind']=='primitive':return primitive[t['name']],False
 if t['kind'] in ['class','valuetype']:return names[t['type_index']],False
 if t['kind']=='generic':
  name=t['definition']['name'];element=t['args'][0]
  if name=='System.Nullable`1':return proto_type(element)
  if name=='System.Collections.Generic.List`1':return proto_type(element)[0],True
  raise ValueError(t)
 if t['kind']=='array':
  if t['element']=={'kind':'primitive','name':'byte'}:return 'bytes',False
  return proto_type(t['element'])[0],True
 raise ValueError(t)
keywords=set('addrspace align allowzero and anyframe anytype asm async await break callconv catch comptime const continue defer else enum errdefer error export extern fn for if inline linksection noalias noinline nosuspend opaque or orelse packed pub resume return sectionconv stdcall struct suspend switch test threadlocal try union unreachable usingnamespace var volatile while'.split())
lines=['syntax = "proto2";','package jp;','']
legacy_enums={};reused_tags=[];emitted_tags=set()
if args.legacy_schema_dir.is_dir():
 for source in sorted(args.legacy_schema_dir.glob('*.proto')):
  text=re.sub(r'//[^\n]*','',source.read_text(encoding='utf-8-sig'))
  for match in re.finditer(r'\benum\s+(\w+)\s*\{([^{}]*)\}',text,re.S):
   for label,value in re.findall(r'(\w+)\s*=\s*(-?\d+)\s*;',match[2]):
    key=(match[1],re.sub(r'[^a-z0-9]','',label.lower()),int(value));legacy_enums.setdefault(key,set()).add(label)
def enum_tag(enumname,tag,value,unique_name):
 key=(enumname,re.sub(r'[^a-z0-9]','',tag.lower()),value);old=legacy_enums.get(key,set())
 chosen=next(iter(old)) if len(old)==1 else None
 if chosen and chosen not in emitted_tags:
  emitted_tags.add(chosen);reused_tags.append({'enum':enumname,'metadata':tag,'legacy':chosen,'value':value});return chosen
 chosen=unique_name+'_'+tag;assert chosen not in emitted_tags,chosen;emitted_tags.add(chosen);return chosen

for e in enums:
 name=names[e['type']['index']];lines.append('enum '+name+' {')
 for v in e['values']:lines.append(f"    {enum_tag(e['type']['name'],v['name'],v['value'],name)} = {v['value']};")
 lines.append('}\n')
for row in rows:
 name=names[row['type']['index']];lines.append('message '+name+' {')
 tags=[]
 for p in row['properties']:
  ty,repeated=proto_type(p['type']);fmt=p['data_format'];fmt=fmt['value'] if isinstance(fmt,dict) else fmt
  if fmt==1:
   assert ty in ['int32','int64'];ty='s'+ty
  if fmt==3:
   assert ty in ['int32','int64','uint32','uint64'];ty={'int32':'sfixed32','int64':'sfixed64','uint32':'fixed32','uint64':'fixed64'}[ty]
  mod='repeated' if repeated else ('required' if p['required'] else 'optional');packed=' [packed = true]' if p['packed'] else ''
  assert p['tag'] not in tags;tags.append(p['tag']);fieldname=('pb_'+p['name']) if p['name'] in keywords else p['name'];lines.append(f"    {mod} {ty} {fieldname} = {p['tag']}{packed};")
 lines.append('}\n')
out=ROOT;out.mkdir(parents=True,exist_ok=True);(out/'JP.proto').write_text('\n'.join(lines)+'\n',encoding='utf-8')
const=['pub const CSProtoIDType = enum(u16) {']+[f"    {v['name']} = {v['value']}," for v in cmd['values']]+['};',''];(out/'constants.zig').write_text('\n'.join(const),encoding='utf-8')
(out/'legacy-enum-map.json').write_text(json.dumps(reused_tags,indent=2)+'\n',encoding='utf-8')
error_enum=next(e for e in enums if e['type']['namespace']=='Protocal.ErrCode' and e['type']['name']=='ErrCodeType')
legacy_constants=args.legacy_schema_dir.parent/'src/constants.zig';old_errors={}
if legacy_constants.is_file():
 text=legacy_constants.read_text(encoding='utf-8-sig');match=re.search(r'pub const ErrCode = enum\([^)]*\)\s*\{(.*?)\};',text,re.S)
 if match:
  for label,value in re.findall(r'(\w+)\s*=\s*(\d+)\s*,',match[1]):old_errors[(re.sub(r'[^a-z0-9]','',label.lower()),int(value))]=label
error_lines=['','pub const ErrCode = enum(u32) {'];error_map=[]
for value in error_enum['values']:
 short=re.sub(r'^errcode','',value['name'],flags=re.I);key=(re.sub(r'[^a-z0-9]','',short.lower()),value['value']);label=old_errors.get(key,short)
 error_lines.append(f"    {label} = {value['value']},");error_map.append({'metadata':value['name'],'label':label,'value':value['value']})
error_lines.extend(['};','']);(out/'constants.zig').write_text('\n'.join(const+error_lines),encoding='utf-8')
(out/'error-code-map.json').write_text(json.dumps(error_map,indent=2)+'\n',encoding='utf-8')
print('generated',len(rows),'messages',len(enums),'enums; reused',len(reused_tags),'legacy enum labels; errors',len(error_map))
