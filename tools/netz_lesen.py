import io
import math
import os

DEFAULT = os.path.join(os.environ['USERPROFILE'], 'OneDrive', 'Documents', 'My Games', 'FarmingSimulator2025',
                       'modSettings', 'FS25_LivingRoads', 'roadNetwork.txt')

KIND = {1: 'spline', 2: 'join', 3: 'segment', 4: 'turn', 5: 'junction'}


def load(path=DEFAULT):
    splines, points, nodes, edges = {}, {}, {}, {}
    global BLOCKED, COST, ROAD, JUNCTIONS, VEHICLE
    BLOCKED, COST, ROAD, JUNCTIONS = set(), {}, {}, []
    VEHICLE = None
    for line in io.open(path, encoding='utf-8'):
        p = line.split()
        if not p:
            continue
        if p[0] == 'S':
            splines[int(p[1])] = {'length': float(p[2]), 'maxWidth': p[3]}
        elif p[0] == 'P':
            points.setdefault(int(p[1]), []).append((float(p[2]), float(p[3])))
        elif p[0] == 'N':
            i = int(p[1])
            nodes[i] = {'spline': int(p[2]), 't': float(p[3]), 'x': float(p[4]), 'y': float(p[5]), 'z': float(p[6]),
                        'dx': float(p[7]), 'dz': float(p[8]), 'prev': int(p[9]), 'next': int(p[10]),
                        'width': float(p[11]), 'lanes': int(p[12]), 'main': p[13] == 'true'}
        elif p[0] == 'B':
            key = (int(p[1]), int(p[2]))
            COST[key] = int(p[4])
            if len(p) > 5:
                ROAD[key] = p[5] == '1'
            if p[3] == '1':
                BLOCKED.add(key)
        elif p[0] == 'J':
            JUNCTIONS.append({'from': int(p[1]), 'to': int(p[2]), 'detour': p[3] == '1', 'points': [],
                              'rank': int(p[5]) if len(p) > 5 else 1})
        elif p[0] == 'Q':
            JUNCTIONS[-1]['points'].append(tuple(float(v) for v in p[1:7]))
        elif p[0] == 'E':
            edges.setdefault(int(p[1]), []).append((int(p[2]), int(p[3]), float(p[4])))
        # the combination of the dump: links, steering centre, boxes, hitches, wheels
        elif p[0] == 'V':
            VEHICLE = {'turnRadius': float(p[1]), 'width': float(p[2]), 'length': float(p[3]), 'steerOffset': float(p[4]),
                       'name': ' '.join(p[5:]), 'units': [], 'steer': None, 'boxes': {}, 'hitches': {}, 'wheels': []}
        elif p[0] == 'U':
            keys = ('hitch', 'length', 'width', 'front', 'back', 'track', 'wheelFront', 'wheelBack')
            VEHICLE['units'].append(dict(zip(keys, (float(v) for v in p[1:9]))))
        elif p[0] == 'T':
            VEHICLE['steer'] = (float(p[1]), float(p[2]))
        elif p[0] == 'C':
            VEHICLE['boxes'][int(p[1])] = ([(float(p[k]), float(p[k + 1])) for k in range(2, 10, 2)], ' '.join(p[10:]))
        elif p[0] == 'H':
            VEHICLE['hitches'][int(p[1])] = (float(p[2]), float(p[3]))
        elif p[0] == 'W':
            VEHICLE['wheels'].append((int(p[1]), p[2] == '1', float(p[3]), float(p[4]), float(p[5])))
    return splines, points, nodes, edges


def nearest(nodes, x, z):
    return min(nodes, key=lambda i: math.hypot(nodes[i]['x'] - x, nodes[i]['z'] - z))
