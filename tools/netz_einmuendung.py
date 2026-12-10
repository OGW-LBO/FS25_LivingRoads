import sys
import math

sys.path.insert(0, 'tools')
import netz_lesen as n

GAP = 30
MAX_COS = 0.87
HEIGHT = 3


def ray_hits(px, pz, dx, dz, nodes, own_spline, y):
    """first hit per other spline of the ray p + u*d (u in 0..GAP) with a lane segment"""
    best = {}
    for i, b in nodes.items():
        c = nodes.get(b['next'])
        if c is None or b['spline'] == own_spline or abs(b['y'] - y) > HEIGHT:
            continue
        ex, ez = c['x'] - b['x'], c['z'] - b['z']
        den = dx * ez - dz * ex
        if abs(den) < 1e-6:
            continue
        wx, wz = b['x'] - px, b['z'] - pz
        u = (wx * ez - wz * ex) / den
        f = (wx * dz - wz * dx) / den
        if 0 <= u <= GAP and 0 <= f <= 1:
            length = math.hypot(ex, ez)
            if abs((dx * ex + dz * ez) / length) > MAX_COS:
                continue
            if b['spline'] not in best or u < best[b['spline']][0]:
                best[b['spline']] = (u, i, f)
    return list(best.values())


def junctions(N, E):
    incoming = set()
    for i, l in E.items():
        for t, k, c in l:
            if k != 4:
                incoming.add(t)
    new = []
    for i, a in N.items():
        if a['next'] == 0 and not [1 for t, k, c in E.get(i, []) if k != 4]:
            for u, seg, f in ray_hits(a['x'], a['z'], a['dx'], a['dz'], N, a['spline'], a['y']):
                new.append((i, N[seg]['next'], 'aus', round(u)))
        if a['prev'] == 0 and i not in incoming:
            for u, seg, f in ray_hits(a['x'], a['z'], -a['dx'], -a['dz'], N, a['spline'], a['y']):
                new.append((seg, i, 'ein', round(u)))
    return new


if __name__ == '__main__':
    S, P, N, E = n.load()
    new = junctions(N, E)
    for x in new:
        print(x, 'spl', N[x[0]]['spline'], '->', N[x[1]]['spline'])
    print(len(new), 'neue Einmuendungen')

    def reach(start, edges):
        seen = {start}
        st = [start]
        while st:
            i = st.pop()
            for t, k, c in edges.get(i, []):
                if k != 4 and t not in seen:
                    seen.add(t)
                    st.append(t)
        return seen

    E2 = {i: list(l) for i, l in E.items()}
    for a, b, kind, u in new:
        E2.setdefault(a, []).append((b, 5, 0))
    target = n.nearest(N, -88, -604)
    print('Ziel ohne Wenden erreichbar vorher', target in reach(847, E), 'nachher', target in reach(847, E2))

    def scc_share(edges, allow_turn):
        import collections
        rev = collections.defaultdict(list)
        for i, l in edges.items():
            for t, k, c in l:
                if allow_turn or k != 4:
                    rev[t].append(i)
        best = 0
        for k in range(5):
            s = 1 + len(N) * k // 5
            fw = set([s]); st = [s]
            while st:
                i = st.pop()
                for t, kk, c in edges.get(i, []):
                    if (allow_turn or kk != 4) and t not in fw:
                        fw.add(t); st.append(t)
            bw = set([s]); st = [s]
            while st:
                i = st.pop()
                for t in rev[i]:
                    if t not in bw:
                        bw.add(t); st.append(t)
            best = max(best, len(fw & bw))
        return round(100 * best / len(N))

    print('beidseitig erreichbar mit Wenden: vorher %d%%, nachher %d%%' % (scc_share(E, True), scc_share(E2, True)))
    print('beidseitig erreichbar ohne Wenden: vorher %d%%, nachher %d%%' % (scc_share(E, False), scc_share(E2, False)))
