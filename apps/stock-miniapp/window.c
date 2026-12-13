#define _GNU_SOURCE
#include "bridge.h"
#include "xdg-shell.h"
#include <errno.h>
#include <fcntl.h>
#include <linux/input.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/eventfd.h>
#include <sys/file.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/resource.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static struct wl_compositor *compositor;
static struct wl_surface *surface;
static struct wl_shm *shm;
static struct xdg_wm_base *wm;
static struct wl_touch *touch;
static struct wl_keyboard *keyboard;
static struct bridge *shared;
static int events[2], keys[2], notify, back_fd;
static int width = HEIGHT, height = WIDTH, active = -1, shown = -1;
static int offset_x, offset_y, vw, vh;
static int transform=WL_OUTPUT_TRANSFORM_90;
static bool configured, dirty, pressed;
static unsigned frames, taps;
static volatile sig_atomic_t quit;
static struct slot { struct wl_buffer *buf; uint32_t *map; int w,h; bool busy; } slots[3];

static void stop(int sig) { quit = 1; }
static int64_t now(void) {
    struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t);
    return (int64_t)t.tv_sec*1000 + t.tv_nsec/1000000;
}
static int memory(int bytes) {
    int fd = syscall(SYS_memfd_create, "stock-window", 0);
    if (fd < 0 || ftruncate(fd, bytes)) { perror("memfd"); exit(1); }
    return fd;
}
static void release(void *p, struct wl_buffer *buf) { ((struct slot *)p)->busy = false; }
static const struct wl_buffer_listener buffer_listener = {release};
static void prepare(struct slot *s) {
    if (s->buf && s->w == width && s->h == height) return;
    if (s->buf) { wl_buffer_destroy(s->buf); munmap(s->map, s->w*s->h*4); }
    int size = width*height*4, fd = memory(size);
    s->map = mmap(NULL, size, PROT_READ|PROT_WRITE, MAP_SHARED, fd, 0);
    if (s->map == MAP_FAILED) exit(1);
    struct wl_shm_pool *pool = wl_shm_create_pool(shm, fd, size);
    s->buf = wl_shm_pool_create_buffer(pool, 0, width,height,width*4,WL_SHM_FORMAT_XRGB8888);
    wl_shm_pool_destroy(pool); close(fd);
    s->w = width; s->h = height;
    wl_buffer_add_listener(s->buf, &buffer_listener, s);
}
static void layout(void) {
    int w = width > height ? HEIGHT : WIDTH, h = width > height ? WIDTH : HEIGHT;
    vw = width; vh = width*h/w;
    if (vh > height) { vh = height; vw = height*w/h; }
    if (!vw || !vh) { quit = 1; return; }
    offset_x = (width-vw)/2; offset_y = (height-vh)/2;
}
// One transform for both drawing and input. Portrait matches the physical panel.
static void panel_xy(int x, int y, int *px, int *py) {
    x -= offset_x; y -= offset_y;
    x = x < 0 ? 0 : x >= vw ? vw-1 : x;
    y = y < 0 ? 0 : y >= vh ? vh-1 : y;
    if (width > height) {
        *px = y*WIDTH/vh; *py = HEIGHT-1-x*HEIGHT/vw;
        if (transform==WL_OUTPUT_TRANSFORM_270) { *px=WIDTH-1-*px; *py=HEIGHT-1-*py; }
    } else {
        *px = x*WIDTH/vw; *py = y*HEIGHT/vh;
        if (transform==WL_OUTPUT_TRANSFORM_180) { *px=WIDTH-1-*px; *py=HEIGHT-1-*py; }
    }
}
static void draw(void) {
    if (!configured || !dirty || quit) return;
    struct slot *s = NULL;
    for (int i = 0; i < 3; i++) if (!slots[i].busy) { s = &slots[i]; break; }
    if (!s) return;
    prepare(s);
    int next = atomic_exchange(&shared->latest, -1);
    if (next >= 0) {
        if (shown >= 0) atomic_store(&shared->frames[shown].in_use, 0);
        shown = next;
        if (++frames == 1) fprintf(stderr,"STOCK first frame\n");
    }
    uint32_t *dst = s->map;
    if (shown < 0 || offset_x || offset_y || vw != width || vh != height)
        for (int i=0; i<width*height; ++i) dst[i]=0x101820;
    if (shown >= 0) {
        const uint32_t (*src)[WIDTH] = shared->frames[shown].pixels;
        if (width == WIDTH && height == HEIGHT && transform!=WL_OUTPUT_TRANSFORM_180)
            memcpy(dst,src,WIDTH*HEIGHT*4);
        else if (width == HEIGHT && height == WIDTH) {
            for (int x=0; x<HEIGHT; ++x) for (int y=0; y<WIDTH; ++y) {
                int i=y*width+x;
                dst[transform==WL_OUTPUT_TRANSFORM_270 ? i : HEIGHT*WIDTH-1-i] = src[x][WIDTH-1-y];
            }
        } else for (int y=offset_y; y<offset_y+vh; ++y) for (int x=offset_x; x<offset_x+vw; ++x) {
            int px,py; panel_xy(x,y,&px,&py); dst[y*width+x] = src[py][px];
        }
    }
    s->busy=true; dirty=false;
    wl_surface_attach(surface,s->buf,0,0);
    wl_surface_damage(surface,0,0,width,height);
    wl_surface_commit(surface);
}
static struct input_event ev(int type,int code,int value) {
    struct input_event e={.type=type,.code=code,.value=value};
    gettimeofday(&e.time,NULL); return e;
}
static void send_input(int fd, struct input_event *e, int n) {
    ssize_t bytes = n * sizeof *e;
    if (write(fd,e,bytes)!=bytes && errno!=EPIPE) { perror("STOCK input"); quit=1; }
}
static void point(int x,int y) {
    int px,py,n=0; panel_xy(x,y,&px,&py);
    struct input_event e[8];
    e[n++]=ev(EV_ABS,ABS_MT_SLOT,0);
    if (!pressed) e[n++]=ev(EV_ABS,ABS_MT_TRACKING_ID,(++taps)%65535);
    e[n++]=ev(EV_ABS,ABS_MT_POSITION_X,px+TOUCH_LEFT);
    e[n++]=ev(EV_ABS,ABS_MT_POSITION_Y,py);
    e[n++]=ev(EV_ABS,ABS_MT_TOUCH_MAJOR,5);
    if (!pressed) e[n++]=ev(EV_KEY,BTN_TOUCH,1);
    e[n++]=ev(EV_SYN,0,0);
    send_input(events[1],e,n); pressed=true;
}
static void finish(void) {
    if (pressed) {
        struct input_event e[]={ev(EV_ABS,ABS_MT_SLOT,0),ev(EV_ABS,ABS_MT_TRACKING_ID,-1),ev(EV_KEY,BTN_TOUCH,0),ev(EV_SYN,0,0)};
        send_input(events[1],e,4); pressed=false;
    }
    active=-1;
}
static void down(void *p,struct wl_touch *t,uint32_t serial,uint32_t time,struct wl_surface *surf,int32_t id,wl_fixed_t fx,wl_fixed_t fy) {
    if (active>=0 || surf!=surface || !configured) return;
    int x=wl_fixed_to_int(fx), y=wl_fixed_to_int(fy);
    if (x>=offset_x && y>=offset_y && x<offset_x+vw && y<offset_y+vh) { active=id; point(x,y); }
}
static void motion(void *p,struct wl_touch *t,uint32_t time,int32_t id,wl_fixed_t x,wl_fixed_t y) {
    if (id==active && pressed) point(wl_fixed_to_int(x),wl_fixed_to_int(y));
}
static void up(void *p,struct wl_touch *t,uint32_t serial,uint32_t time,int32_t id) { if (active==id) finish(); }
static void cancel(void *p,struct wl_touch *t) { finish(); }
static void frame(void *p,struct wl_touch *t) {}
static const struct wl_touch_listener gestures={.down=down,.motion=motion,.up=up,.frame=frame,.cancel=cancel};
static void keymap(void *p,struct wl_keyboard *k,uint32_t format,int fd,uint32_t size) { close(fd); }
static void enter(void *p,struct wl_keyboard *k,uint32_t serial,struct wl_surface *s,struct wl_array *a) {}
static void leave(void *p,struct wl_keyboard *k,uint32_t serial,struct wl_surface *s) { finish(); }
static void key(void *p,struct wl_keyboard *k,uint32_t serial,uint32_t time,uint32_t code,uint32_t state) {
    if (state==WL_KEYBOARD_KEY_STATE_PRESSED && (code==KEY_BACK || code==KEY_ESC)) {
        // Both Denial side gestures produce the same Back key. Never
        // forward the claimed swipe itself to the stock gesture recognizer.
        finish();
        if (eventfd_write(back_fd,1)==0) fprintf(stderr,"STOCK back\n");
    }
}
static void modifiers(void *p,struct wl_keyboard *k,uint32_t s,uint32_t d,uint32_t l,uint32_t locked,uint32_t group) {}
static const struct wl_keyboard_listener keyboard_listener={
    .keymap=keymap,.enter=enter,.leave=leave,.key=key,.modifiers=modifiers
};
static void caps(void *p,struct wl_seat *seat,uint32_t mask) {
    if (!keyboard && (mask&WL_SEAT_CAPABILITY_KEYBOARD)) {
        keyboard=wl_seat_get_keyboard(seat);
        wl_keyboard_add_listener(keyboard,&keyboard_listener,NULL);
    } else if (keyboard && !(mask&WL_SEAT_CAPABILITY_KEYBOARD)) {
        wl_keyboard_destroy(keyboard); keyboard=NULL;
    }
    if (!touch && (mask&WL_SEAT_CAPABILITY_TOUCH)) {
        touch=wl_seat_get_touch(seat); wl_touch_add_listener(touch,&gestures,NULL);
    } else if (touch && !(mask&WL_SEAT_CAPABILITY_TOUCH)) {
        finish(); wl_touch_destroy(touch); touch=NULL;
    }
}
static const struct wl_seat_listener seat_listener={.capabilities=caps};
static void geometry(void *p,struct wl_output *o,int32_t x,int32_t y,int32_t pw,int32_t ph,
                     int32_t subpixel,const char *make,const char *model,int32_t rotation) {
    if (transform!=rotation) {
        finish(); transform=rotation; dirty=true;
    }
    fprintf(stderr,"STOCK output transform=%d\n",rotation);
}
static void mode(void *p,struct wl_output *o,uint32_t flags,int32_t w,int32_t h,int32_t refresh) {}
static const struct wl_output_listener output_listener={.geometry=geometry,.mode=mode};
static void global(void *p,struct wl_registry *r,uint32_t name,const char *type,uint32_t version) {
    if (!strcmp(type,"wl_output")) wl_output_add_listener(wl_registry_bind(r,name,&wl_output_interface,1),&output_listener,NULL);
    if (!strcmp(type,"wl_compositor")) compositor=wl_registry_bind(r,name,&wl_compositor_interface,1);
    if (!strcmp(type,"wl_shm")) shm=wl_registry_bind(r,name,&wl_shm_interface,1);
    if (!strcmp(type,"xdg_wm_base")) wm=wl_registry_bind(r,name,&xdg_wm_base_interface,1);
    if (!strcmp(type,"wl_seat")) wl_seat_add_listener(wl_registry_bind(r,name,&wl_seat_interface,1),&seat_listener,NULL);
}
static void removed(void *p,struct wl_registry *r,uint32_t name) {}
static const struct wl_registry_listener registry_listener={global,removed};
static void ping(void *p,struct xdg_wm_base *w,uint32_t serial) { xdg_wm_base_pong(w,serial); }
static const struct xdg_wm_base_listener wm_listener={ping};
static void configure(void *p,struct xdg_surface *s,uint32_t serial) {
    xdg_surface_ack_configure(s,serial); configured=dirty=true; layout();
    fprintf(stderr,"STOCK configured %dx%d touch=%d\n",width,height,touch!=NULL);
}
static const struct xdg_surface_listener surface_listener={configure};
static void resize(void *p,struct xdg_toplevel *t,int32_t w,int32_t h,struct wl_array *states) {
    if (w>0 && h>0 && w<=2048 && h<=2048 && (w!=width || h!=height)) {
        finish(); width=w; height=h;
    }
}
static void closed(void *p,struct xdg_toplevel *t) { quit=1; }
static const struct xdg_toplevel_listener top_listener={.configure=resize,.close=closed};
static void run_stock(int fd, pid_t parent, const char *shim) {
    if (prctl(PR_SET_PDEATHSIG,SIGKILL) || getppid()!=parent) _exit(122);
    close(events[1]); close(keys[1]);
    int nullfd=open("/dev/null",O_RDWR|O_CLOEXEC);
    if (nullfd<0 || dup2(nullfd,STDIN_FILENO)<0 || dup2(nullfd,STDOUT_FILENO)<0 ||
        dup2(nullfd,STDERR_FILENO)<0) _exit(124);
    struct rlimit limit={0,0}; setrlimit(RLIMIT_CORE,&limit);
    char args[100]; snprintf(args,sizeof args,"%d,%d,%d,%d,%d",fd,notify,events[0],keys[0],back_fd);
    if (chdir("/oem/YoudaoDictPen/output") || clearenv()) _exit(123);
    setenv("PATH","/bin:/sbin:/usr/bin:/usr/sbin",1);
    setenv("HOME","/",1);
    setenv("LD_LIBRARY_PATH","/oem/YoudaoDictPen/output/libs:/etc/miniapp/jsapis:/etc/miniapp/messageknife",1);
    setenv("LD_PRELOAD",shim,1); setenv("DENIAL_FALCON_FDS",args,1);
    signal(SIGPIPE,SIG_DFL);
    execl("/usr/bin/miniapp","/usr/bin/miniapp",(char *)NULL);
    perror("miniapp"); _exit(127);
}
int main(int argc,char **argv) {
    if (argc!=2 || access(argv[1],R_OK)) return 2;
    int lock=open("/userdisk/denial/run/stock-window.lock",O_RDWR|O_CREAT|O_CLOEXEC,0600);
    if (lock<0 || flock(lock,LOCK_EX|LOCK_NB)) return 3;
    signal(SIGPIPE,SIG_IGN); signal(SIGINT,stop); signal(SIGTERM,stop); signal(SIGHUP,stop);
    struct wl_display *display=wl_display_connect(NULL);
    if (!display) { perror("Wayland"); return 4; }
    wl_registry_add_listener(wl_display_get_registry(display),&registry_listener,NULL);
    if (wl_display_roundtrip(display)<0 || !compositor || !shm || !wm) return 5;
    xdg_wm_base_add_listener(wm,&wm_listener,NULL);
    surface=wl_compositor_create_surface(compositor);
    struct xdg_surface *xs=xdg_wm_base_get_xdg_surface(wm,surface);
    xdg_surface_add_listener(xs,&surface_listener,NULL);
    struct xdg_toplevel *top=xdg_surface_get_toplevel(xs);
    xdg_toplevel_add_listener(top,&top_listener,NULL);
    xdg_toplevel_set_title(top,"原厂桌面"); xdg_toplevel_set_app_id(top,"pen.stock");
    xdg_toplevel_set_fullscreen(top,NULL); wl_surface_commit(surface);
    int retries=1;
restart: ;
    int fd=memory(sizeof *shared);
    shared=mmap(NULL,sizeof *shared,PROT_READ|PROT_WRITE,MAP_SHARED,fd,0);
    notify=eventfd(0,EFD_NONBLOCK);
    back_fd=eventfd(0,EFD_SEMAPHORE);
    if (back_fd<0) return 6;
    if (shared==MAP_FAILED || notify<0 || pipe2(events,O_NONBLOCK) || pipe2(keys,O_NONBLOCK)) return 6;
    atomic_init(&shared->latest,-1);
    for (int i=0;i<3;i++) atomic_init(&shared->frames[i].in_use,0);
    pid_t parent=getpid(), child=fork();
    if (child<0) return 7;
    if (!child) run_stock(fd,parent,argv[1]);
    close(fd); close(events[0]); close(keys[0]);
    int status=0; int64_t deadline=now()+30000;
    bool crashed=false;
    while (!quit) {
        if (waitpid(child,&status,WNOHANG)==child) {
            child=0;
            crashed=WIFSIGNALED(status) && (WTERMSIG(status)==SIGSEGV || WTERMSIG(status)==SIGABRT);
            break;
        }
        if (shown<0 && now()>deadline) { fprintf(stderr,"STOCK startup timeout\n"); break; }
        draw();
        int pending=wl_display_flush(display);
        if (pending<0 && errno!=EAGAIN) break;
        struct pollfd fds[]={{wl_display_get_fd(display),POLLIN|(pending<0?POLLOUT:0),0},{notify,POLLIN,0}};
        if (poll(fds,2,250)<0 && errno!=EINTR) break;
        if (fds[0].revents&(POLLHUP|POLLERR|POLLNVAL)) break;
        if ((fds[0].revents&POLLIN) && wl_display_dispatch(display)<0) break;
        if (fds[1].revents&POLLIN) { uint64_t v; if (read(notify,&v,sizeof v)>0) dirty=true; }
    }
    if (child>0) {
        kill(child,SIGTERM);
        for (int i=0;i<40;i++) {
            if (waitpid(child,&status,WNOHANG)==child) { child=0; break; }
            usleep(50000);
        }
        if (child>0) { kill(child,SIGKILL); waitpid(child,&status,0); }
    }
    fprintf(stderr,"STOCK end status=%d frames=%u taps=%u\n",status,frames,taps);
    if (crashed && !quit && frames && retries-- > 0 && !wl_display_get_error(display)) {
        fprintf(stderr,"STOCK restarting after firmware crash\n");
        close(back_fd); close(notify); close(events[1]); close(keys[1]);
        munmap(shared,sizeof *shared);
        active=shown=-1; pressed=false; frames=taps=0; dirty=true;
        goto restart;
    }
    wl_display_disconnect(display);
    return frames?0:8;
}
