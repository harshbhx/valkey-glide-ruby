#include <pthread.h>
typedef void (*cb_t)(int);
static void *run(void *p) { ((cb_t)p)(42); return 0; }
int call_async(cb_t cb) {
  pthread_t t;
  if (pthread_create(&t, 0, run, (void *)cb)) return -1;
  pthread_detach(t);
  return 0;
}
