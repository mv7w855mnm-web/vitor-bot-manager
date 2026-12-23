#!/usr/bin/env python3
# Original geometric app icon: three server trays. Standard-library PNG.
import math, struct, zlib
from pathlib import Path
n=1024
def rounded(x,y,x0,y0,x1,y1,r):
    a=max(x0+r-x, 0, x-x1+r); b=max(y0+r-y, 0, y-y1+r)
    return a*a+b*b <= r*r and x0<=x<=x1 and y0<=y<=y1
def chunk(k,v): return struct.pack(">I",len(v))+k+v+struct.pack(">I",zlib.crc32(k+v)&0xffffffff)
data=bytearray()
for y in range(n):
    data.append(0)
    for x in range(n):
        c=(11,14,20)
        if rounded(x,y,134,134,890,890,160): c=(21,26,35)
        for j in range(3):
            top=250+j*185
            if rounded(x,y,230,top,794,top+141,29):
                c=(69,80,97)
                if rounded(x,y,234,top+4,790,top+137,25): c=(42,50,64)
                if (x-300)**2+(y-top-70)**2<24**2: c=(21,145,255)
                if rounded(x,y,612,top+62,737,top+78,8): c=(157,171,188)
        data.extend(c)
p=Path(__file__).resolve().parent.parent/"Assets.xcassets/AppIcon.appiconset/AppIcon.png"
p.write_bytes(b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",n,n,8,2,0,0,0))+chunk(b"IDAT",zlib.compress(data,9))+chunk(b"IEND",b""))
