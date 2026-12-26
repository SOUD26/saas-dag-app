import subprocess,sys,re,collections
db=sys.argv[1]; out=sys.argv[2]
D={'post_person_lock','site_rows_lock','cover_lock','sites_lock','posts_lock','shift_write_lock','next_case_no'}
v=subprocess.run(['psql',db,'-qAtF','\t','-c',"select camino, tipo, veredicto, count(*) from espia.vio group by 1,2,3"],stdout=subprocess.PIPE,text=True,check=True).stdout
vistos=collections.defaultdict(collections.Counter)
def corta(l):
    r=[]
    for x in l:
        r.append(x)
        if x in D: break
    return r
for l in v.splitlines():
    c,t,ver,n=l.split('\t'); vistos[' > '.join(corta(c.split(' > ')))][ver]+=int(n)
cab=None; tot=falt=0
for l in open(out):
    if re.match(r'[A-Z]',l): cab=l.strip() if l.startswith('SE MIDE') else None; pend=[]; 
    if cab and l.startswith('SE MIDE'): print(cab)
    elif cab and l.startswith('  '):
        p=l.strip(); p=re.sub(r'la app: \w+ \w+ > ','',p); p=re.sub(r'«[^»]*» > ','',p); q=p.split('|')[0].split(' > ')
        if len(q)>1 and q[-1]==q[-2]: q=q[:-1]
        k=' > '.join(q); tot+=1
        s=vistos.get(k)
        if not s: falt+=1
        print('   ', 'visto' if s else 'FALTA', k, dict(s) if s else '')
print(tot,'caminos,',falt,'sin ejercitar')
