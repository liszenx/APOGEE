"""Builds the app's logo assets from assets/apogee-logo.png (navy mark and wordmark on white).
Outputs: ui/logo-mark.png and ui/logo-mark-dark.png (transparent mark for light/dark themes), ui/logo.png
(transparent full logo, used in the PDF report), ui/icon.png and desktop/apogee.ico (mark on a white tile).
Usage: python assets/make_logo.py"""
from pathlib import Path
from PySide6.QtGui import QImage, QPainter, QColor, QGuiApplication
from PySide6.QtCore import Qt, QRect, QRectF
root=Path(__file__).resolve().parents[1]
app=QGuiApplication([])
src=QImage(str(root/'assets/apogee-logo.png')).convertToFormat(QImage.Format.Format_RGBA8888)
W,H=src.width(),src.height()

def transparent(img,dark=False):
    """White becomes transparent (colour-to-alpha). For the dark theme the navy parts become light ink."""
    img=img.convertToFormat(QImage.Format.Format_RGBA8888)
    w,h=img.width(),img.height();bpl=img.bytesPerLine()
    b=bytearray(img.constBits().tobytes()) if hasattr(img.constBits(),'tobytes') else bytearray(bytes(img.constBits()))
    for y in range(h):
        o=y*bpl
        for x in range(w):
            i=o+4*x;r,g,bl=b[i],b[i+1],b[i+2]
            a=max(255-r,255-g,255-bl)
            if a==0:b[i+3]=0;continue
            f=255/a
            r=max(0,min(255,round(255-(255-r)*f)));g=max(0,min(255,round(255-(255-g)*f)));bl=max(0,min(255,round(255-(255-bl)*f)))
            if dark and max(r,g,bl)<90:r,g,bl=236,238,241
            b[i],b[i+1],b[i+2],b[i+3]=r,g,bl,a
    out=QImage(bytes(b),w,h,bpl,QImage.Format.Format_RGBA8888)
    return out.copy()

def crop(rect,size):
    """The region scaled to fit a size×size square, centred on white (white turns transparent later)."""
    part=src.copy(rect).scaled(size,size,Qt.AspectRatioMode.KeepAspectRatio,Qt.TransformationMode.SmoothTransformation)
    out=QImage(size,size,QImage.Format.Format_RGBA8888);out.fill(QColor('#ffffff'))
    p=QPainter(out);p.drawImage((size-part.width())//2,(size-part.height())//2,part);p.end()
    return out

mark=QRect(255,318,795,525)                  # the A, rocket and arc
full=QRect(230,300,800,680)                  # mark and wordmark
transparent(crop(mark,256)).save(str(root/'ui/logo-mark.png'))
transparent(crop(mark,256),dark=True).save(str(root/'ui/logo-mark-dark.png'))
transparent(src.copy(full).scaled(900,900,Qt.AspectRatioMode.KeepAspectRatio,Qt.TransformationMode.SmoothTransformation)).save(str(root/'ui/logo.png'))

# Icon: the mark on a white rounded tile, readable on light and dark taskbars.
icon=QImage(256,256,QImage.Format.Format_ARGB32_Premultiplied);icon.fill(Qt.GlobalColor.transparent)
p=QPainter(icon);p.setRenderHint(QPainter.RenderHint.Antialiasing);p.setRenderHint(QPainter.RenderHint.SmoothPixmapTransform)
p.setBrush(QColor('#ffffff'));p.setPen(Qt.PenStyle.NoPen);p.drawRoundedRect(QRectF(8,8,240,240),48,48)
p.drawImage(QRectF(22,22,212,212),transparent(crop(mark,256)));p.end()
icon.save(str(root/'ui/icon.png'))
(root/'desktop').mkdir(exist_ok=True)
assert icon.save(str(root/'desktop/apogee.ico'),'ICO'),'ICO writer missing'
print('logo assets written')
