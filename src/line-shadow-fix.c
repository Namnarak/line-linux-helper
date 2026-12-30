#define _GNU_SOURCE
#include <xcb/xcb.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include <signal.h>
#include <sys/signalfd.h>
#include <poll.h>
#include <unistd.h>
#include <errno.h>
#include <strings.h>

typedef struct { int x,y,w,h; } Rect;
typedef struct { xcb_window_t id; Rect r; } Main;
typedef struct { xcb_window_t id; bool existed; uint32_t original; } Watch;
static xcb_connection_t *c; static xcb_window_t root; static uint32_t mask;
static xcb_atom_t opacity, clients, netname, desktop_file, utf8; static Watch *watch; static size_t nw;
typedef struct { xcb_window_t id; xcb_atom_t type; uint8_t format; uint32_t len; void *data; } IconWatch;
static IconWatch *icons; static size_t ni; static bool fix_desktop;
static const char desktop_id[] = "line-linux-helper";
static xcb_atom_t atom(const char *s){xcb_intern_atom_reply_t *r=xcb_intern_atom_reply(c,xcb_intern_atom(c,0,strlen(s),s),NULL); if(!r){fprintf(stderr,"Cannot intern %s\n",s);exit(1);} xcb_atom_t a=r->atom;free(r);return a;}
static xcb_get_property_reply_t *prop(xcb_window_t w,xcb_atom_t a){return xcb_get_property_reply(c,xcb_get_property(c,0,w,a,XCB_GET_PROPERTY_TYPE_ANY,0,4096),NULL);}
static int icon_find(xcb_window_t w){for(size_t i=0;i<ni;i++)if(icons[i].id==w)return (int)i;return -1;}
static bool icon_is_ours(xcb_get_property_reply_t *p){return p&&p->type==utf8&&p->format==8&&xcb_get_property_value_length(p)==(int)strlen(desktop_id)&&!memcmp(xcb_get_property_value(p),desktop_id,strlen(desktop_id));}
static void icon_apply(xcb_window_t w){
  xcb_get_property_reply_t *p=prop(w,desktop_file);if(!p)return;
  int i=icon_find(w);
  if(i<0){
    if(p->bytes_after || (p->type!=XCB_ATOM_NONE && p->format!=8 && p->format!=16 && p->format!=32)){free(p);return;}
    IconWatch a={.id=w,.type=p->type,.format=p->format,.len=(uint32_t)xcb_get_property_value_length(p)};
    if(a.len){a.data=malloc(a.len);if(!a.data){free(p);return;}memcpy(a.data,xcb_get_property_value(p),a.len);}
    IconWatch *v=realloc(icons,(ni+1)*sizeof *v);if(!v){free(a.data);free(p);return;}icons=v;icons[ni++]=a;
  }
  bool ours=icon_is_ours(p);free(p);
  if(!ours){xcb_change_property(c,XCB_PROP_MODE_REPLACE,w,desktop_file,utf8,8,strlen(desktop_id),desktop_id);xcb_flush(c);}
}
static void icon_forget(xcb_window_t w){int i=icon_find(w);if(i>=0){free(icons[i].data);icons[i]=icons[--ni];}}
static void icon_restore(void){for(size_t i=0;i<ni;i++){IconWatch *a=&icons[i];xcb_get_property_reply_t *p=prop(a->id,desktop_file);bool ours=icon_is_ours(p);free(p);if(ours){if(a->type==XCB_ATOM_NONE)xcb_delete_property(c,a->id,desktop_file);else xcb_change_property(c,XCB_PROP_MODE_REPLACE,a->id,desktop_file,a->type,a->format,a->len/(a->format/8),a->data);}free(a->data);}free(icons);}
static bool unnamed(xcb_window_t w){xcb_get_property_reply_t *a=prop(w,XCB_ATOM_WM_NAME),*b=prop(w,netname);bool ok=a&&b&&!xcb_get_property_value_length(a)&&!xcb_get_property_value_length(b);free(a);free(b);return ok;}
static bool line_class(xcb_window_t w){
  static const char *const classes[]={"line.exe","linelauncher.exe"};
  xcb_get_property_reply_t *p=prop(w,XCB_ATOM_WM_CLASS);bool ok=false;
  if(p&&p->format==8){
    const char *value=xcb_get_property_value(p);size_t remaining=xcb_get_property_value_length(p);
    while(remaining){
      size_t length=strnlen(value,remaining);
      for(size_t i=0;i<sizeof(classes)/sizeof(classes[0]);i++)
        if(length==strlen(classes[i])&&!strncasecmp(value,classes[i],length)){ok=true;break;}
      if(ok||length==remaining)break;
      value+=length+1;remaining-=length+1;
    }
  }
  free(p);return ok;
}
static bool geometry(xcb_window_t w,Rect *r,int *depth){xcb_get_geometry_reply_t *g=xcb_get_geometry_reply(c,xcb_get_geometry(c,w),NULL);if(!g)return false;xcb_translate_coordinates_reply_t *t=xcb_translate_coordinates_reply(c,xcb_translate_coordinates(c,w,root,0,0),NULL);if(!t){free(g);return false;}*r=(Rect){t->dst_x,t->dst_y,g->width,g->height};*depth=g->depth;free(g);free(t);return true;}
static int find(xcb_window_t w){for(size_t i=0;i<nw;i++)if(watch[i].id==w)return (int)i;return -1;}
static void forget(xcb_window_t w){int i=find(w);if(i>=0)watch[i]=watch[--nw];}
static void hide(xcb_window_t w){xcb_get_property_reply_t *p=prop(w,opacity);if(!p)return;bool zero=p->type==XCB_ATOM_CARDINAL&&p->format==32&&xcb_get_property_value_length(p)==4&&*(uint32_t*)xcb_get_property_value(p)==0;free(p);if(!zero){uint32_t v=0;xcb_change_property(c,XCB_PROP_MODE_REPLACE,w,opacity,XCB_ATOM_CARDINAL,32,1,&v);xcb_flush(c);}}
static void add_watch(xcb_window_t w){if(find(w)<0){xcb_get_property_reply_t *p=prop(w,opacity);if(!p)return;bool exists=p->type!=XCB_ATOM_NONE;if(exists&&(p->type!=XCB_ATOM_CARDINAL||p->format!=32||xcb_get_property_value_length(p)!=4)){free(p);return;}Watch a={w,exists,exists?*(uint32_t*)xcb_get_property_value(p):0};free(p);uint32_t em=XCB_EVENT_MASK_PROPERTY_CHANGE|XCB_EVENT_MASK_STRUCTURE_NOTIFY;xcb_generic_error_t *e=xcb_request_check(c,xcb_change_window_attributes_checked(c,w,XCB_CW_EVENT_MASK,&em));if(e){free(e);return;}Watch *v=realloc(watch,(nw+1)*sizeof *v);if(!v){fprintf(stderr,"Out of memory\n");exit(1);}watch=v;watch[nw++]=a;fprintf(stderr,"Tracking 0x%x\n",w);}hide(w);}
static bool edge(Rect m,Rect s){int x=m.x,y=m.y,w=m.w,h=m.h;for(int t=1;t<=64;t++){Rect a[]={{x,y-t,w,t},{x,y+h,w,t},{x-t,y,t,h},{x+w,y,t,h},{x-t,y-t,t,t},{x+w,y-t,t,t},{x-t,y+h,t,t},{x+w,y+h,t,t}};for(size_t i=0;i<8;i++)if(s.x==a[i].x&&s.y==a[i].y&&s.w==a[i].w&&s.h==a[i].h)return true;}return false;}
/* The sign-in window cannot be resized, but its size hints say it can, so KWin tiles it at screen
 * edges. Wine rewrites the hints when LINE resizes a window, which lifts this again.
 * shortcut: recognised by its size at 100% DPI; add the other sizes if users scale Wine. */
static void lock_sign_in(xcb_window_t w,Rect r){
  if(r.w!=604||r.h!=416)return;
  xcb_get_property_reply_t *n=prop(w,XCB_ATOM_WM_NAME);bool named=n&&xcb_get_property_value_length(n)==4&&!memcmp(xcb_get_property_value(n),"LINE",4);free(n);if(!named)return;
  xcb_get_property_reply_t *p=prop(w,XCB_ATOM_WM_NORMAL_HINTS);uint32_t h[18];
  if(!p||p->format!=32||xcb_get_property_value_length(p)!=sizeof h){free(p);return;}
  memcpy(h,xcb_get_property_value(p),sizeof h);free(p);
  if((h[0]&48)==48&&h[5]==604&&h[6]==416&&h[7]==604&&h[8]==416)return;
  h[0]|=48;h[5]=h[7]=604;h[6]=h[8]=416; /* PMinSize | PMaxSize */
  xcb_change_property(c,XCB_PROP_MODE_REPLACE,w,XCB_ATOM_WM_NORMAL_HINTS,XCB_ATOM_WM_SIZE_HINTS,32,18,h);
}
static void main_candidate(xcb_window_t w,Main *m,size_t *n){for(size_t i=0;i<*n;i++)if(m[i].id==w)return;xcb_get_window_attributes_reply_t *a=xcb_get_window_attributes_reply(c,xcb_get_window_attributes(c,w),NULL);if(!a)return;bool managed=!a->override_redirect&&a->_class==XCB_WINDOW_CLASS_INPUT_OUTPUT;bool visible=a->map_state==XCB_MAP_STATE_VIEWABLE;free(a);if(!managed)return;
/* Watch class changes even if the window is not yet mapped. */
uint32_t em=XCB_EVENT_MASK_PROPERTY_CHANGE|XCB_EVENT_MASK_STRUCTURE_NOTIFY;
xcb_change_window_attributes(c,w,XCB_CW_EVENT_MASK,&em);
if(!visible||!line_class(w))return;
if(fix_desktop)icon_apply(w);
Rect r;int depth;if(!geometry(w,&r,&depth)||(depth!=24&&depth!=32))return;lock_sign_in(w,r);m[(*n)++]=(Main){w,r};}
static void scan(void){xcb_query_tree_reply_t *q=xcb_query_tree_reply(c,xcb_query_tree(c,root),NULL);if(!q)return;xcb_window_t *kids=xcb_query_tree_children(q);size_t n=xcb_query_tree_children_length(q);xcb_get_property_reply_t *p=prop(root,clients);size_t nc=p&&p->type==XCB_ATOM_WINDOW&&p->format==32?(size_t)xcb_get_property_value_length(p)/4:0;Main *m=calloc(n+nc+1,sizeof *m);if(!m){free(p);free(q);return;}size_t nm=0;for(size_t i=0;i<nc;i++)main_candidate(((xcb_window_t*)xcb_get_property_value(p))[i],m,&nm);for(size_t i=0;i<n;i++)main_candidate(kids[i],m,&nm);if(nm)for(size_t i=0;i<n;i++){xcb_window_t w=kids[i];bool same=false;for(size_t j=0;j<nm;j++)if((w&~mask)==(m[j].id&~mask)){same=true;break;}if(!same)continue;xcb_get_window_attributes_reply_t *a=xcb_get_window_attributes_reply(c,xcb_get_window_attributes(c,w),NULL);if(!a)continue;bool ok=a->override_redirect&&a->map_state==XCB_MAP_STATE_VIEWABLE;free(a);if(!ok)continue;Rect r;int depth;if(!geometry(w,&r,&depth)||depth!=32||!unnamed(w))continue;for(size_t j=0;j<nm;j++)if((w&~mask)==(m[j].id&~mask)&&edge(m[j].r,r)){add_watch(w);break;}}free(m);free(p);free(q);xcb_flush(c);}
static void restore(void){for(size_t i=0;i<nw;i++){Watch a=watch[i];xcb_get_property_reply_t *p=prop(a.id,opacity);bool zero=p&&p->type==XCB_ATOM_CARDINAL&&p->format==32&&xcb_get_property_value_length(p)==4&&*(uint32_t*)xcb_get_property_value(p)==0;free(p);if(!zero)continue;if(a.existed)xcb_change_property(c,XCB_PROP_MODE_REPLACE,a.id,opacity,XCB_ATOM_CARDINAL,32,1,&a.original);else xcb_delete_property(c,a.id,opacity);}xcb_flush(c);xcb_get_input_focus_reply_t *r=xcb_get_input_focus_reply(c,xcb_get_input_focus(c),NULL);free(r);}
int main(void){sigset_t ss;sigemptyset(&ss);sigaddset(&ss,SIGTERM);sigaddset(&ss,SIGINT);if(sigprocmask(SIG_BLOCK,&ss,NULL)<0)return 1;int sf=signalfd(-1,&ss,SFD_CLOEXEC);if(sf<0)return 1;int sn=0;c=xcb_connect(NULL,&sn);if(xcb_connection_has_error(c)){fprintf(stderr,"Cannot connect to X11/XWayland DISPLAY\n");return 1;}const xcb_setup_t *setup=xcb_get_setup(c);mask=setup->resource_id_mask;xcb_screen_iterator_t it=xcb_setup_roots_iterator(setup);while(sn--&&it.rem)xcb_screen_next(&it);if(!it.rem)return 1;root=it.data->root;opacity=atom("_NET_WM_WINDOW_OPACITY");clients=atom("_NET_CLIENT_LIST");netname=atom("_NET_WM_NAME");desktop_file=atom("_KDE_NET_WM_DESKTOP_FILE");utf8=atom("UTF8_STRING");
const char *session=getenv("XDG_SESSION_TYPE"), *desktop=getenv("XDG_CURRENT_DESKTOP");
bool wayland_session=session&&!strcasecmp(session,"wayland");
fix_desktop=desktop&&strcasestr(desktop,"KDE");
uint32_t em=XCB_EVENT_MASK_SUBSTRUCTURE_NOTIFY|XCB_EVENT_MASK_PROPERTY_CHANGE;xcb_generic_error_t *err=xcb_request_check(c,xcb_change_window_attributes_checked(c,root,XCB_CW_EVENT_MASK,&em));if(err){free(err);return 1;}if(wayland_session)fprintf(stderr,"Wayland session detected; using XWayland XCB backend. Native Wayland surfaces are not accessible through XCB.\n");else fprintf(stderr,"Using X11 XCB backend.\n");fprintf(stderr,"LINE shadow fix v5 ready (line.exe/linelauncher.exe; Wine only)\n");scan();struct pollfd fds[]={{xcb_get_file_descriptor(c),POLLIN,0},{sf,POLLIN,0}};bool run=true;while(run&&!xcb_connection_has_error(c)){bool rescan=false;xcb_generic_event_t *ev;while((ev=xcb_poll_for_event(c))){switch(ev->response_type&127){case XCB_PROPERTY_NOTIFY:{xcb_property_notify_event_t *e=(void*)ev;if(e->atom==opacity&&find(e->window)>=0)hide(e->window);else if(fix_desktop&&e->atom==desktop_file&&icon_find(e->window)>=0){if(line_class(e->window))icon_apply(e->window);}else if((e->window==root&&e->atom==clients)||e->atom==XCB_ATOM_WM_CLASS||e->atom==XCB_ATOM_WM_NORMAL_HINTS)rescan=true;break;}case XCB_DESTROY_NOTIFY:forget(((xcb_destroy_notify_event_t*)ev)->window);icon_forget(((xcb_destroy_notify_event_t*)ev)->window);rescan=true;break;case XCB_CREATE_NOTIFY:case XCB_MAP_NOTIFY:case XCB_UNMAP_NOTIFY:case XCB_CONFIGURE_NOTIFY:case XCB_REPARENT_NOTIFY:rescan=true;break;}free(ev);}if(rescan){scan();continue;}int r=poll(fds,2,-1);if(r<0){if(errno==EINTR)continue;break;}if(fds[1].revents&POLLIN)run=false;if(fds[0].revents&(POLLERR|POLLHUP|POLLNVAL))break;}int failed=xcb_connection_has_error(c);if(!failed){restore();icon_restore();}else{for(size_t i=0;i<ni;i++)free(icons[i].data);free(icons);}free(watch);xcb_disconnect(c);close(sf);return failed?1:0;}
