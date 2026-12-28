def sub(f,pairs):
    s=open(f).read()
    for p in pairs:
        a,b=p[0],p[1];n=p[2] if len(p)>2 else 1
        assert s.count(a)==n,(f,s.count(a),a[:90]); s=s.replace(a,b)
    open(f,'w').write(s)
def cut(f,a,b,new=''):
    s=open(f).read(); assert s.count(a)==1,(f,s.count(a),a[:90]); i=s.index(a); j=s.index(b,i+1); open(f,'w').write(s[:i]+new+s[j:])
