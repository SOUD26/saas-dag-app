"""Modelo del compromiso de una alerta (PR 226, tercera vuelta). Sin base: solo la regla.
Correr:  python3 docs/disenos/una-alerta-no-se-calla-gratis.modelo.py          (menos de un minuto; termina en "TODO BIEN" o dice qué se rompió)

No prueba una lista de casos: recorre TODAS las jugadas posibles de varias personas que quieren tener la alerta callada,
en cualquier orden y momento, y busca dos cosas:
  1. un círculo: una forma de volver al mismo punto sin que la administración la oiga. Si existe, se calla para siempre.
  2. si no hay círculo, cuánto es lo más que puede tardar en oírla la administración, aunque todos se pongan de acuerdo.
Además cambia una regla a la vez (las trampas) y comprueba que el modelo encuentra el círculo o el castigo injusto.

El tiempo va en pasos. Un paso = 15 min: "voy" y cubrir hasta 3 pasos (45 min), resolver en el sitio 2 (30 min, más largo que lo real), llamada 4, aplazar 32 (8 horas), y cada peldaño de la escalera 1.
No entran como jugadas las decisiones de la administración (cancelar, quitar el sitio) ni que el teléfono vuelva: son hechos
reales, suenan y no los controla quien quiere callarla. Esos van como casos en las pruebas de la base (C311 a C320).
"""
import sys
sys.setrecursionlimit(10**6)
VOY,SITIO,LLAMADA,APLAZO,ESC=3,2,4,32,1
OIDA='la oye la administración'

class Regla:
  # Lo que dice el diseño. Cada trampa cambia uno.
  por_tipo=False          # la vez libre se cuenta por tipo de promesa y no por cadena
  llegar_limpia=False     # llegar devuelve la vez libre y se puede volver a decir "voy"
  segunda_calla=False     # la segunda caída no suena si otro va a tiempo
  soltar_gratis=False     # "No puedo llegar" no cuenta si otro va a tiempo
  renovar_gratis=False    # correr la hora nunca cuenta (lo de hoy)
  aplazo_sin_cuenta=False # aplazar otra vez no avisa a la administración
  def __init__(s,**k):
    for a,b in k.items(): assert hasattr(s,a),a; setattr(s,a,b)

# Estado: (personas, llamada, aplazo, caídas, peldaño, reloj, usos)
#  persona = None | (tipo, resta, máxima_prometida, cambios, cambios_del_otro_tipo)  +  si ya marcó llegada
#  llamada = resta o -1 (gastada) o None (sin usar) ; aplazo = resta o 0 ; usos = veces que se aplazó
def inicio(n): return (tuple((None,False) for _ in range(n)),None,0,0,0,ESC,0)

def vivas(e): return any(p for p,_ in e[0]) or (e[1] or 0)>0 or e[2]>0

def cae(R,e,otra=False):
  """Una caída. La cuenta es de la alerta. 1.ª: suena a supervisores y monitoreo si no va nadie más. 2.ª: administración."""
  ps,ll,ap,c,pel,rel,us=e
  c+=1
  if c>=2 and not (R.segunda_calla and vivas(e)): return OIDA
  if vivas(e) and not otra: return (ps,ll,ap,min(c,2),pel,rel,us)
  return (ps,ll,ap,min(c,2),max(pel,1),ESC,us)

def con(e,i,p,llego=None):
  ps=list(e[0]); ps[i]=(p,ps[i][1] if llego is None else llego); return (tuple(ps),)+e[1:]

def jugadas(R,e,hecho):
  """Todo lo que alguien puede tocar ahora: (nombre, estado que queda)."""
  ps,ll,ap,c,pel,rel,us=e
  tipos=('voy','resuelvo') if hecho=='persona' else ('cubro',)
  for i,(p,llego) in enumerate(ps):
    if not p and not llego:
      for t in tipos:
        for h in range(1,VOY+1):
          x=(ps,ll,0)+e[3:]                       # quien va reemplaza al aplazo: manda su hora
          yield f'{i} dice {t} {h}',con(x,i,(t,h,h,0,0))
    if p:
      t,r,m,n,o=p; tope=SITIO if t=='sitio' else VOY
      for t2 in ((t,) if t=='sitio' else tipos):
        for h in range(1,tope+1):
          if h==r and t2==t: continue
          n1,o1=(n,o) if t2==t or not R.por_tipo else (o,n)
          if h<=m: yield f'{i} cambia a {t2} {h}',con(e,i,(t2,h,m,n1,o1)); continue
          n1=min(n1+1,2); y=con(e,i,(t2,h,h,n1,o1))
          if n1>=2 and not R.renovar_gratis: y=cae(R,y,otra=True)
          yield f'{i} corre la hora a {t2} {h}',y
      if t=='sitio' and R.llegar_limpia: yield f'{i} vuelve a decir voy',con(e,i,('voy',VOY,VOY,0,0),False)
      y=con(e,i,None)
      yield f'{i} no puede llegar',(y if R.soltar_gratis and vivas(y) else cae(R,y))
      if t!='sitio' and hecho=='persona':        # en un puesto vacío llegar lo cubre: la alerta deja de urgir
        z=tuple((None,l) if q and q[0]!='sitio' else (q,l) for q,l in ps)
        y=con((z,)+e[1:],i,('sitio',SITIO,SITIO,0 if R.llegar_limpia else n,0 if R.llegar_limpia else o),not R.llegar_limpia)
        yield f'{i} llega',y
      if hecho=='puesto':
        for j,(q,l2) in enumerate(ps):
          if q or j==i: continue
          for h in range(1,VOY+1):                # reemplazar: hereda la cadena
            y=con(con(e,i,None),j,(t,h,max(h,m),min(n+(h>m),2),o))
            if h>m and n+1>=2 and not R.renovar_gratis: y=cae(R,y,otra=True)
            yield f'{j} reemplaza a {i} con {h}',y
    if not p and llego:
      yield f'{i} pide más tiempo en el sitio',con(e,i,('sitio',SITIO,SITIO,0,0))
  if hecho=='persona' and ll is None:
    for h in (1,LLAMADA): yield f'llamada {h}',(ps,h)+e[2:]
  if hecho=='puesto' and not vivas(e):
    y=(ps,ll,APLAZO,c,pel,rel,min(us+1,2))
    yield 'aplaza',(OIDA if us+1>=2 and not R.aplazo_sin_cuenta else y)

def pasa(R,e):
  """Un paso de reloj."""
  ps,ll,ap,c,pel,rel,us=e
  if not vivas(e):
    if rel>1: return (ps,ll,ap,c,pel,rel-1,us)
    return OIDA if pel>=1 else (ps,ll,ap,c,pel+1,ESC,us)
  antes=ap
  n=[]; caen=0
  for p,l in ps:
    if p:
      p=(p[0],p[1]-1,p[2]-1)+p[3:]
      if p[1]<=0: p=None; caen+=1
    n.append((p,l))
  if ll and ll>0:
    ll-=1
    if ll==0: ll=-1; caen+=1                     # la llamada se venció y el teléfono no reportó
  ap=max(ap-1,0)                                  # aplazo cumplido: suena, y no es falla de nadie
  e=(tuple(n),ll,ap,c,pel,rel,us)
  if antes and not ap and not vivas(e): e=e[:5]+(ESC,us)
  for _ in range(caen):
    e=cae(R,e)
    if e==OIDA: return e
  return e

def norma(e):                                     # las personas son iguales entre sí
  return e if e==OIDA else (tuple(sorted(e[0],key=str)),)+e[1:]

def recorre(R,n,hecho,tope=400000):
  """Devuelve (círculo o None, pasos máximos hasta que la oye la administración, estados)."""
  ini=norma(inicio(n)); ar={}; pila=[ini]
  while pila:
    e=pila.pop()
    if e in ar or e==OIDA: continue
    ar[e]=[(t,norma(y),0) for t,y in jugadas(R,e,hecho)]+[('pasa el tiempo',norma(pasa(R,e)),1)]
    pila+= [y for _,y,_ in ar[e]]
    if len(ar)>tope: raise SystemExit('demasiados estados')
  # componentes (Tarjan sin recursión)
  num={};low={};comp={};st=[];k=0;nc=0
  for s0 in ar:
    if s0 in num: continue
    w=[(s0,iter(ar[s0]))]; num[s0]=low[s0]=k; k+=1; st.append(s0)
    while w:
      v,it=w[-1]
      for _,y,_ in it:
        if y==OIDA: continue
        if y not in num:
          num[y]=low[y]=k; k+=1; st.append(y); w.append((y,iter(ar[y]))); break
        if y not in comp: low[v]=min(low[v],num[y])
      else:
        w.pop()
        if w: low[w[-1][0]]=min(low[w[-1][0]],low[v])
        if low[v]==num[v]:
          while True:
            x=st.pop(); comp[x]=nc
            if x==v: break
          nc+=1
  for v in ar:                                    # círculo con tiempo adentro = callada sin fin
    for t,y,d in ar[v]:
      if d and y!=OIDA and comp[y]==comp[v]: return (v,y),None,len(ar)
  largo=[0]*nc                                    # comp sale en orden inverso: los destinos ya están
  por={}
  for v in ar: por.setdefault(comp[v],[]).append(v)
  for q in range(nc):
    largo[q]=max((d+(0 if y==OIDA else largo[comp[y]]) for v in por[q] for _,y,d in ar[v] if y==OIDA or comp[y]!=q),default=0)
  return None,largo[comp[ini]],len(ar)

# --- Casos con nombre: la regla no castiga a quien no falló
def corre(R,hecho,n,*pasos):
  e=inicio(n)
  for x in pasos:
    if e==OIDA: return e
    if isinstance(x,int):
      for _ in range(x):
        e=pasa(R,e)
        if e==OIDA: return e
    else:
      op=dict(jugadas(R,e,hecho)); assert x in op,(x,sorted(op)); e=op[x]
  return e
def caidas(e): return 'administración' if e==OIDA else e[3]

CASOS=[
 ('K1 corre la hora una vez: no cuenta','persona',2,['0 dice voy 2',1,'0 corre la hora a voy 3'],0),
 ('K2 la corre dos veces: cuenta una','persona',2,['0 dice voy 2',1,'0 corre la hora a voy 3',1,'0 corre la hora a voy 3'],1),
 ('K3 la corre tres veces: administración','persona',2,['0 dice voy 2',1,'0 corre la hora a voy 3',1,'0 corre la hora a voy 3',1,'0 corre la hora a voy 3'],'administración'),
 ('K4 cambia de tipo para correrla: cuenta igual','persona',2,['0 dice voy 2',1,'0 corre la hora a resuelvo 3',1,'0 corre la hora a voy 3'],1),
 ('K5 adelanta la hora y la devuelve: no cuenta','persona',2,['0 dice voy 3','0 cambia a voy 1','0 cambia a voy 3'],0),
 ('K6 se suman tres, cada uno más tarde: nadie falló','persona',3,['0 dice voy 1','1 dice voy 2','2 dice voy 3'],0),
 ('K7 entra otro después de una caída y corre su hora una vez: sigue en una','persona',2,['0 dice voy 1',1,'1 dice voy 1','1 corre la hora a voy 3'],1),
 ('K8 trampa: soltar a propósito y volver a empezar, dos veces','persona',2,['0 dice voy 3',2,'0 no puede llegar','0 dice voy 3',2,'0 no puede llegar'],'administración'),
 ('K9 trampa: dos se turnan, siempre con el otro en camino','persona',2,['0 dice voy 3','1 dice voy 3','0 no puede llegar','0 dice voy 3','1 no puede llegar'],'administración'),
 ('K10 uno llega: al otro no le cuenta','persona',2,['0 dice voy 1','1 dice voy 3','0 llega'],0),
 ('K11 llegó y no resolvió: una caída','persona',2,['0 dice voy 1','0 llega',2],1),
 ('K12 llegó, pide más tiempo y tampoco: administración','persona',2,['0 dice voy 1','0 llega',2,'0 pide más tiempo en el sitio',2],'administración'),
 ('K19 llegó y corre la hora una vez: no cuenta','persona',2,['0 dice voy 1','0 llega',1,'0 corre la hora a sitio 2'],0),
 ('K20 ya la había corrido en camino, llega y la corre otra vez: cuenta','persona',2,['0 dice voy 1','0 corre la hora a voy 3','0 llega',1,'0 corre la hora a sitio 2'],1),
 ('K13 cubre, lo reemplazan antes: no cuenta','puesto',2,['0 dice cubro 3','1 reemplaza a 0 con 2'],0),
 ('K14 se reemplazan y corren la hora: la cadena se hereda','puesto',2,['0 dice cubro 3',1,'1 reemplaza a 0 con 3',1,'0 reemplaza a 1 con 3'],1),
 ('K15 aplaza y se cumple la hora: suena y no es falla','puesto',2,['aplaza',APLAZO],0),
 ('K16 aplaza dos veces seguidas: administración','puesto',2,['aplaza',APLAZO,'aplaza'],'administración'),
 ('K17 aplazada, alguien sale a cubrir y no llega: suena a su hora, no a la del aplazo','puesto',2,['aplaza','0 dice cubro 1',1],1),
 ('K18 aplazar, mandar a alguien que falla y aplazar otra vez: administración','puesto',2,['aplaza','0 dice cubro 1',1,'aplaza'],'administración'),
]
TRAMPAS=[('la vez libre se cuenta por tipo',dict(por_tipo=True),'persona'),
 ('llegar devuelve la vez libre',dict(llegar_limpia=True),'persona'),
 ('la segunda caída calla si otro va a tiempo',dict(segunda_calla=True),'persona'),
 ('soltar es gratis si otro va a tiempo',dict(soltar_gratis=True),'persona'),
 ('correr la hora nunca cuenta (lo de hoy)',dict(renovar_gratis=True),'persona'),
 ('aplazar otra vez no avisa',dict(aplazo_sin_cuenta=True),'puesto')]

if __name__=='__main__':
  mal=0
  R=Regla()
  for nom,h,n,p,q in CASOS:
    v=caidas(corre(R,h,n,*p)); ok=v==q; mal+=not ok; print('ok ' if ok else 'MAL',nom,'' if ok else f'-> {v}, se esperaba {q}')
  for h in ('persona','puesto'):
    for n in (1,2,3):
      c,l,k=recorre(R,n,h); mal+=c is not None
      print(('MAL hay círculo' if c else f'ok  sin círculo; lo más que tarda: {l*15} min'),f'· hecho {h}, {n} persona(s), {k} estados',c or '')
  for nom,k,h in TRAMPAS:
    c,l,_=recorre(Regla(**k),2,h); r=None if c else recorre(R,2,h)[1]
    ok=c is not None or l>r; mal+=not ok
    print('ok ' if ok else 'MAL','trampa:',nom,'->','callada sin fin' if c else f'tarda {l*15} min en vez de {r*15}')
  print('TODO BIEN' if not mal else f'{mal} MAL'); sys.exit(bool(mal))
