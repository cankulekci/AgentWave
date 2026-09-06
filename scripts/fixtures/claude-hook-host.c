#include <stdio.h>
#include <unistd.h>
#include <sys/wait.h>
#include <string.h>
int main(int argc,char **argv) {
    if(argc!=2)return 64;
    char line[8192];
    while(fgets(line,sizeof(line),stdin)) {
        int fds[2]; if(pipe(fds))return 1;
        pid_t pid=fork();
        if(pid==0) {
            dup2(fds[0],0); close(fds[0]); close(fds[1]);
            execl(argv[1],argv[1],"--claude",NULL); _exit(127);
        }
        close(fds[0]); write(fds[1],line,strlen(line)); close(fds[1]);
        int status;waitpid(pid,&status,0);
        if(status!=0)return 1;
    }
    return 0;
}
