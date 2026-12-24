package io.github.lucaperullo.musyca;

import java.io.*;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.cert.*;
import javax.net.ssl.*;

/** Joining a home that announced itself. Its certificate has to be the announced one before a byte is sent. */
final class Join {
    static final class Answer{
        final String text;final byte[] certificate;
        Answer(String text,byte[] certificate){this.text=text;this.certificate=certificate;}
    }
    /** The home said no, and `text` is what it sent */
    static final class Refused extends IOException{
        final String text;
        Refused(int code,String text){super("The home answered "+code);this.text=text;}
    }
    /** The first 32 hex digits of the SHA-256 of a certificate: what a home announces */
    static String mark(byte[] certificate){
        try{
            byte[] hash=MessageDigest.getInstance("SHA-256").digest(certificate);
            StringBuilder out=new StringBuilder();
            for(int i=0;i<16;i++)out.append(Character.forDigit(hash[i]>>4&15,16)).append(Character.forDigit(hash[i]&15,16));
            return out.toString();
        }catch(java.security.NoSuchAlgorithmException e){throw new IllegalStateException(e);}
    }
    /** The certificate written into the answer is the one the connection showed */
    static boolean same(String base64,byte[] certificate){
        try{return MessageDigest.isEqual(java.util.Base64.getDecoder().decode(base64),certificate);}
        catch(IllegalArgumentException broken){return false;}
    }
    private static void announced(java.security.cert.Certificate shown,String id)throws CertificateException{
        if(!mark(shown.getEncoded()).equals(id))throw new CertificateException("This is not the home it claims to be.");
    }
    /** A first home gets every playlist this device has, also those another home once had: nothing is lost to its empty list. */
    static void bring(java.util.Set<String> dirty,java.util.Set<String> deleted,java.util.List<String> own){
        dirty.addAll(own);deleted.clear();
    }
    static Answer post(String host,int port,String id,String body)throws Exception{
        if(!id.matches("[0-9a-f]{32}"))throw new IOException("This is not the home it claims to be.");
        SSLContext ssl=SSLContext.getInstance("TLS");
        byte[][] seen=new byte[1][];
        ssl.init(null,new TrustManager[]{new X509TrustManager(){
            public void checkClientTrusted(X509Certificate[] chain,String type)throws CertificateException{throw new CertificateException();}
            public void checkServerTrusted(X509Certificate[] chain,String type)throws CertificateException{
                if(chain==null||chain.length==0)throw new CertificateException();
                announced(chain[0],id);seen[0]=chain[0].getEncoded();
            }
            public X509Certificate[] getAcceptedIssuers(){return new X509Certificate[0];}
        }},null);
        HttpsURLConnection h=(HttpsURLConnection)new URL("https://"+host+":"+port+"/join").openConnection();
        // The name inside a home's certificate is not its address: the certificate itself is what counts.
        h.setHostnameVerifier((name,session)->{
            try{
                announced(session.getPeerCertificates()[0],id);return true;
            }catch(Exception rejected){return false;}
        });
        h.setSSLSocketFactory(ssl.getSocketFactory());h.setInstanceFollowRedirects(false);
        h.setConnectTimeout(4200);h.setReadTimeout(9000);h.setRequestMethod("POST");
        h.setRequestProperty("Content-Type","application/json");h.setRequestProperty("Connection","close");h.setDoOutput(true);
        byte[] data=body.getBytes(StandardCharsets.UTF_8);h.setFixedLengthStreamingMode(data.length);
        try{
            try(OutputStream out=h.getOutputStream()){out.write(data);}
            int code=h.getResponseCode();
            String text=read(code==200?h.getInputStream():h.getErrorStream());
            if(code!=200)throw new Refused(code,text);
            if(seen[0]==null)throw new IOException("This is not the home it claims to be.");
            return new Answer(text,seen[0]);
        }finally{h.disconnect();}
    }
    private static String read(InputStream in)throws IOException{
        if(in==null)return "";
        try(InputStream src=in;ByteArrayOutputStream all=new ByteArrayOutputStream()){
            byte[] buffer=new byte[4096];int n;
            while((n=src.read(buffer))>=0){all.write(buffer,0,n);if(all.size()>65536)throw new IOException("Answer too long");}
            return all.toString("UTF-8");
        }
    }
}
