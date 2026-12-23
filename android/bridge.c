#include <jni.h>
#include "../engine/crates/musyca-phone/engine.h"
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
