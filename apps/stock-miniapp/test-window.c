#define main stock_main
#include "window.c"
#undef main
#include <assert.h>

// Simulate each Denial output transform, then feed the same physical point
// through the window's inverse projection. Also check the optimized blits.
int main(void) {
    for (int r=0;r<4;r++) {
        transform=r;
        width=r%2?HEIGHT:WIDTH;
        height=r%2?WIDTH:HEIGHT;
        layout();
        for (int y=0;y<HEIGHT;y++) for (int x=0;x<WIDTH;x++) {
            int xs[]={x,HEIGHT-1-y,WIDTH-1-x,y};
            int ys[]={y,x,HEIGHT-1-y,WIDTH-1-x};
            int px,py;
            panel_xy(xs[r],ys[r],&px,&py);
            assert(px==x && py==y);
            if (r%2) {
                int i=(WIDTH-1-x)*HEIGHT+y;
                assert((r==3?i:WIDTH*HEIGHT-1-i)==ys[r]*width+xs[r]);
            }
        }
    }
    // A landscape page maps bottom-up to decreasing panel X. The side
    // gestures start on opposite ends of the panel's long (Y) axis.
    transform=WL_OUTPUT_TRANSFORM_90;
    width=HEIGHT; height=WIDTH; layout();
    int x,y;
    panel_xy(480,265,&x,&y); assert(x==265 && y==479);
    panel_xy(480,100,&x,&y); assert(x==100 && y==479);
    panel_xy(0,133,&x,&y); assert(x==133 && y==959);
    panel_xy(959,133,&x,&y); assert(x==133 && y==0);
    int fds[2]; assert(pipe2(fds,O_NONBLOCK)==0);
    events[1]=fds[1]; configured=true;
    down(NULL,NULL,1,0,surface,0,(width-24)*256,(height-24)*256);
    assert(pressed);
    cancel(NULL,NULL);
    assert(!pressed && active==-1 && !quit);
    back_fd=eventfd(0,EFD_NONBLOCK);
    assert(back_fd>=0);
    key(NULL,NULL,0,0,KEY_BACK,WL_KEYBOARD_KEY_STATE_PRESSED);
    key(NULL,NULL,0,0,KEY_BACK,WL_KEYBOARD_KEY_STATE_RELEASED);
    eventfd_t pending;
    assert(eventfd_read(back_fd,&pending)==0 && pending==1);
    key(NULL,NULL,0,0,KEY_HOME,WL_KEYBOARD_KEY_STATE_PRESSED);
    assert(eventfd_read(back_fd,&pending)==-1 && errno==EAGAIN);
    close(back_fd);
    assert(!quit);
    puts("PASS 4 transforms, 1021440 pixels, corner touch, cancellation, Back");
}
