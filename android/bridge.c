#include <jni.h>
#include "../engine/crates/musyca-phone/engine.h"
#include <stdlib.h>
#include <string.h>
#define J(n) Java_io_github_lucaperullo_musyca_Engine_##n
extern int ym_poll(uint64_t,uint8_t*,int,int*);
extern void ym_report(uint64_t,int,int64_t,int64_t,int,int64_t);
static JavaVM *vm;
static jclass engine;
static jmethodID received;
static void event(uint64_t token,const char *data) {
    JNIEnv *env;
    int attach=(*vm)->GetEnv(vm,(void**)&env,JNI_VERSION_1_6)!=JNI_OK;
    if(attach && (*vm)->AttachCurrentThread(vm,&env,NULL)!=JNI_OK)return;
    size_t len=strlen(data);
    jbyteArray msg=(*env)->NewByteArray(env,len);
    if(msg) {
        (*env)->SetByteArrayRegion(env,msg,0,len,(const jbyte*)data);
        (*env)->CallStaticVoidMethod(env,engine,received,(jlong)token,msg);
        (*env)->DeleteLocalRef(env,msg);
    }
    if(attach)(*vm)->DetachCurrentThread(vm);
}
JNIEXPORT void JNICALL J(open)(JNIEnv *e,jclass c,jstring path){
    (*e)->GetJavaVM(e,&vm);
    engine=(*e)->NewGlobalRef(e,c);
    received=(*e)->GetStaticMethodID(e,c,"received","(J[B)V");
    const char *s=(*e)->GetStringUTFChars(e,path,NULL);
    ym_open(s,event);
    (*e)->ReleaseStringUTFChars(e,path,s);
}
JNIEXPORT void JNICALL J(load)(JNIEnv *e,jclass c,jlong t,jstring id){
    const char *s=(*e)->GetStringUTFChars(e,id,NULL);
    ym_load(t,s);
    (*e)->ReleaseStringUTFChars(e,id,s);
}
JNIEXPORT void JNICALL J(next)(JNIEnv *e,jclass c,jstring id){
    const char *s=id?(*e)->GetStringUTFChars(e,id,NULL):NULL;
    ym_next(s);
    if(s)(*e)->ReleaseStringUTFChars(e,id,s);
}
JNIEXPORT void JNICALL J(command)(JNIEnv *e,jclass c,jlong t,jint k,jlong ms){
    switch(k){case 0:ym_stop(t);break;case 1:ym_play(t);break;case 2:ym_pause(t);break;case 3:ym_seek(t,ms);break;}
}
JNIEXPORT jint JNICALL J(poll)(JNIEnv *e,jclass c,jlong t,jobject data,jintArray state){
    int info[5]={0};
    int n=ym_poll(t,(*e)->GetDirectBufferAddress(e,data),(*e)->GetDirectBufferCapacity(e,data),info);
    (*e)->SetIntArrayRegion(e,state,0,5,info);
    return n;
}
JNIEXPORT void JNICALL J(report)(JNIEnv *e,jclass c,jlong t,jint g,jlong p,jlong total,jlong us){
    ym_report(t,g,p,total,p<total,us);
}
// ---- How loud the singer is, and songs in files, which play through here so that the singer can be taken out of them
typedef struct { SingFile *file,*ahead; char *path; Sing *sing; long at; int rate; float gone; int16_t *voice; int room; } Own;
static int own_ahead(void *me,double start,double seconds,int *rate,int16_t *out,int room){
    Own *o=me;
    if(!o->ahead)o->ahead=sing_file_open(o->path);
    return o->ahead?sing_file_fetch(o->ahead,start,seconds,rate,out,room):0;
}
JNIEXPORT void JNICALL J(singerModel)(JNIEnv *e,jclass c,jstring path,jlong offset,jlong size){
    const char *s=(*e)->GetStringUTFChars(e,path,NULL);
    sing_model_in(s,(long)offset,(long)size);
    (*e)->ReleaseStringUTFChars(e,path,s);
}
JNIEXPORT void JNICALL J(singer)(JNIEnv *e,jclass c,jfloat level,jboolean ready){sing_set(level,ready);}
JNIEXPORT jint JNICALL J(singerState)(JNIEnv *e,jclass c){return sing_state();}
JNIEXPORT void JNICALL J(ownClose)(JNIEnv *e,jclass c,jlong h){
    Own *o=(Own*)h;
    if(!o)return;
    sing_destroy(o->sing);sing_file_close(o->file);sing_file_close(o->ahead);
    free(o->path);free(o->voice);free(o);
}
JNIEXPORT jlong JNICALL J(ownOpen)(JNIEnv *e,jclass c,jstring path){
    Own *o=calloc(1,sizeof(Own));
    if(!o)return 0;
    const char *s=(*e)->GetStringUTFChars(e,path,NULL);
    o->path=strdup(s);
    (*e)->ReleaseStringUTFChars(e,path,s);
    int16_t first[2];
    o->file=sing_file_open(o->path);
    if(!o->file||sing_file_fetch(o->file,0,.001,&o->rate,first,1)<1||!(o->sing=sing_create(own_ahead,o))){J(ownClose)(e,c,(jlong)o);return 0;}
    sing_song(o->sing,sing_file_length(o->file));
    return (jlong)o;
}
JNIEXPORT jint JNICALL J(ownRate)(JNIEnv *e,jclass c,jlong h){return ((Own*)h)->rate;}
JNIEXPORT jlong JNICALL J(ownLength)(JNIEnv *e,jclass c,jlong h){return (jlong)(1000*sing_file_length(((Own*)h)->file));}
JNIEXPORT void JNICALL J(ownSeek)(JNIEnv *e,jclass c,jlong h,jlong frame){((Own*)h)->at=(long)frame;sing_seek(((Own*)h)->sing);}
/* The next frames, 16 bit and two channels. 0: the song is over. */
JNIEXPORT jint JNICALL J(ownPull)(JNIEnv *e,jclass c,jlong h,jobject data){
    Own *o=(Own*)h;
    int16_t *pcm=(*e)->GetDirectBufferAddress(e,data);
    int room=(int)((*e)->GetDirectBufferCapacity(e,data)/4),rate=o->rate;
    if(o->room<room){
        int16_t *more=realloc(o->voice,(size_t)room*4);
        if(!more)return 0;
        o->voice=more;o->room=room;
    }
    int n=sing_file_fetch(o->file,(double)o->at/o->rate,(double)room/o->rate,&rate,pcm,room);
    if(n<=0||rate!=o->rate)return 0;
    sing_voice(o->sing,(double)o->at/o->rate,rate,2,pcm,o->voice,n);
    sing_mix(&o->gone,pcm,o->voice,n,2,rate);
    o->at+=n;
    return n;
}
