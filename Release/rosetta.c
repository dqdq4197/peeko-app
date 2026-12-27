// 인텔용 점검에서만 쓴다. Rosetta에서 16KB에 어긋난 큰 메모리에 MADV_FREE를 부르면 돌려주지 않은 앞쪽까지 버려지는 macOS의 결함을 피한다.
#include <sys/mman.h>
#include <errno.h>
#include <stdint.h>
static void*even(void*a,size_t n,int p,int f,int d,off_t o){
  if(a||!(f&MAP_ANON)||(f&MAP_FIXED)||n<(1UL<<20))return mmap(a,n,p,f,d,o);
  char*b=mmap(0,n+16384,p,f,d,o); if(b==MAP_FAILED)return b; size_t len=(n+4095)&~4095UL;
  char*q=(char*)(((uintptr_t)b+16383)&~16383UL); if(q>b)munmap(b,q-b); char*end=b+((n+16384+4095)&~4095UL); if(end>q+len)munmap(q+len,end-(q+len)); return q;}
__attribute__((used,section("__DATA,__interpose")))static struct{const void*a,*b;}t[]={{(void*)even,(void*)mmap}};
