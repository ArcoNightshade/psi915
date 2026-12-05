/* Stub: membar_* for the syntax check. */
#ifndef _STUB_SYS_ATOMIC_H
#define	_STUB_SYS_ATOMIC_H
static inline void membar_producer(void) { __atomic_thread_fence(__ATOMIC_RELEASE); }
static inline void membar_consumer(void) { __atomic_thread_fence(__ATOMIC_ACQUIRE); }
static inline void membar_enter(void) { __atomic_thread_fence(__ATOMIC_SEQ_CST); }
static inline void membar_exit(void) { __atomic_thread_fence(__ATOMIC_SEQ_CST); }
#endif
