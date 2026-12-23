package io.github.lucaperullo.musyca;

import android.content.Context;
import android.graphics.*;
import android.os.Build;
import android.util.Log;
import java.io.*;
import java.nio.*;
import java.util.*;

// All live imagery stays on RenderThread. The F16 buffer is a calibration table,
// never a screenshot. One program handles tab and slider optics at every density.
final class Optics {
    static boolean available=Build.VERSION.SDK_INT>=33;
    static BitmapShader table;
    static String liquid, surface;
    static final int WIDTH=201,HEIGHT=835;
    static void initialize(Context ctx){
        if(!available||table!=null)return;
        try{
            liquid=Store.text(ctx.getAssets().open("liquid.agsl"));
            surface=Store.text(ctx.getAssets().open("surface.agsl"));
            byte[] data=new byte[WIDTH*HEIGHT*8];
            try(DataInputStream in=new DataInputStream(ctx.getAssets().open("lens.f16"))){in.readFully(data);}
            Bitmap bitmap=Bitmap.createBitmap(WIDTH,HEIGHT,Bitmap.Config.RGBA_F16);
            bitmap.copyPixelsFromBuffer(ByteBuffer.wrap(data));
            BitmapShader sampler=new BitmapShader(bitmap,Shader.TileMode.CLAMP,Shader.TileMode.CLAMP);
            sampler.setFilterMode(BitmapShader.FILTER_MODE_LINEAR);
            new RuntimeShader(surface);
            new RuntimeShader(liquid);
            table=sampler;
        }catch(IOException|IllegalArgumentException ex){
            Log.e("Optics","Shader unavailable",ex);available=false;
        }
    }

    static final class Body {
        final RenderNode texture=new RenderNode("Frost");
        final RuntimeShader shader;
        final float density;
        int previousW,previousH,previousR;
        float previousLift=-1;
        
        Body(float d){
            density=d;shader=new RuntimeShader(surface);
        }
        // A single backdrop crop feeds both independently shaped surfaces.
        // Rasterize the low frequency material once per layout point. Ink remains full resolution.
        void draw(Canvas out,RenderNode source,int x,int y,int w,int h,int navTop,float lift){
            if(w<=0||h<=0)return;
            int extra=Math.round(21*density);
            float scale=Math.min(.5f,1f/density);
            int tw=(int)Math.ceil((w+2*extra)*scale), th=(int)Math.ceil((h+2*extra)*scale);
            lift=Math.round(Math.max(0,Math.min(1.13f,lift))*10)*.10f;
            if(w!=previousW||h!=previousH||navTop!=previousR||lift!=previousLift){
                shader.setFloatUniform("dp",density*scale);
                shader.setFloatUniform("origin",extra*scale,extra*scale);
                shader.setFloatUniform("width",w/density);
                shader.setFloatUniform("height",h/density);
                shader.setFloatUniform("navTop",navTop/density);
                shader.setFloatUniform("held",lift);
                RenderEffect material=RenderEffect.createRuntimeShaderEffect(shader,"page");
                float blur=1.48f*density*scale;
                texture.setRenderEffect(RenderEffect.createChainEffect(material,
                    RenderEffect.createBlurEffect(blur,blur,Shader.TileMode.CLAMP)));
                previousW=w;previousH=h;previousR=navTop;previousLift=lift;
            }
            texture.setPosition(0,0,tw,th);
            Canvas canvas=texture.beginRecording();
            canvas.scale(scale,scale);canvas.translate(extra-x,extra-y);
            canvas.drawRenderNode(source);texture.endRecording();
            out.save();out.translate(x-extra,y-extra);out.scale(1/scale,1/scale);
            out.drawRenderNode(texture);out.restore();
        }
    }

    static final class Lens {
        final RenderNode patch=new RenderNode("Refracting lens");
        final RuntimeShader shader;
        final float density;
        final boolean tab;
        int prevW,prevH;
        float prevX=-1,prevY=-1,prevStrength=-1;
        Lens(float d,boolean isTab){
            density=d;tab=isTab;
            shader=new RuntimeShader(liquid);
            shader.setInputBuffer("field",table);
            shader.setFloatUniform("dp",d);
            shader.setFloatUniform("isTab",isTab?1:0);
        }
        void draw(Canvas canvas,RenderNode image,RenderNode labels,float cx,float cy,float rx,float ry,float lift){
            if(lift<.006f||!canvas.isHardwareAccelerated())return;
            float intensity=Math.min(1,lift);
            // Keep a stable allocation while the physical lens grows and shrinks.
            int w=2*(int)Math.ceil(rx+7*density),h=2*(int)Math.ceil(ry+13*density);
            if(tab){w=Math.max(w,(int)(132*density));h=Math.max(h,(int)(100*density));}
            else {w=Math.max(w,(int)(96*density));h=Math.max(h,(int)(80*density));}
            int left=Math.round(cx)-w/2,top=Math.round(cy)-h/2;
            if(prevW!=w||prevH!=h||rx!=prevX||ry!=prevY||prevStrength!=intensity){
                shader.setFloatUniform("center",(float)(w/2),(float)(h/2));
                shader.setFloatUniform("extent",rx/density,ry/density);
                shader.setFloatUniform("strength",intensity);
                shader.setFloatUniform("inkOffset",h);
                patch.setRenderEffect(RenderEffect.createRuntimeShaderEffect(shader,"src"));
                prevW=w;prevH=h;prevX=rx;prevY=ry;prevStrength=intensity;
            }
            patch.setPosition(0,0,w,tab?h*2:h);
            Canvas c=patch.beginRecording();
            c.save();c.clipRect(0,0,w,h);c.translate(-left,-top);c.drawRenderNode(image);c.restore();
            if(tab){
                c.save();c.clipRect(0,h,w,h*2);c.translate(-left,h-top);c.drawRenderNode(labels);c.restore();
            }
            patch.endRecording();
            canvas.save();canvas.translate(left,top);canvas.clipRect(0,0,w,h);
            canvas.drawRenderNode(patch);canvas.restore();
        }
    }
}
