static void plain_shader(unsigned shader,int count,const char *const *text,const int *lengths) {
    size_t total=0;
    for(int i=0;i<count;++i) total+=lengths && lengths[i]>=0 ? (size_t)lengths[i]:strlen(text[i]);
    char *source=calloc(total+1,1), *output=calloc(total*2+1024,1);
    if(!source || !output) {
        free(source);free(output);
        ((void (*)(unsigned,int,const char *const *,const int *))vendor_address("glShaderSource"))(shader,count,text,lengths);
        return;
    }
    size_t used=0;
    for(int i=0;i<count;++i) {
        size_t n=lengths && lengths[i]>=0 ? (size_t)lengths[i]:strlen(text[i]);
        memcpy(source+used,text[i],n);used+=n;
    }
    const char *cursor=source;
    char *out=output;
    const char *start;
    while((start=strstr(cursor,"layout(std140) uniform "))) {
        memcpy(out,cursor,start-cursor);out+=start-cursor;
        const char *name=start+strlen("layout(std140) uniform ");
        const char *brace=strchr(name,'{'), *end=brace?strchr(brace,'}'):NULL;
        const char *semicolon=end?strchr(end,';'):NULL;
        if(!brace || !end || !semicolon) {
            strcpy(out,start);
            cursor=NULL;
            break;
        }
        char block[128]={0};size_t n=0;
        while(name[n] && !isspace((unsigned char)name[n]) && n<sizeof(block)-1) {block[n]=name[n];++n;}
        out+=sprintf(out,"struct %s ",block);
        memcpy(out,brace,end-brace+1);out+=end-brace+1;
        out+=sprintf(out,"; uniform %s ",block);
        memcpy(out,end+1,semicolon-end);out+=semicolon-end;
        cursor=semicolon+1;
    }
    if(cursor) strcpy(out,cursor);
    const char *modified=output;
    ((void (*)(unsigned,int,const char *const *,const int *))vendor_address("glShaderSource"))(shader,1,&modified,NULL);
    free(output);free(source);
}
