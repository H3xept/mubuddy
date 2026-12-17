"""Small orthographic depth-buffer renderer for the CAD preview and 3MF thumbnail."""
import numpy as np


def rgb(value):
    return tuple(int(value[i:i + 2], 16) / 255 for i in (1, 3, 5))


def mesh_image(meshes, bodies, colors, width=1200, height=950, azimuth=-63, elevation=48, recess_plane=None):
    """Orthographic triangle renderer with a depth buffer, so internal faces stay hidden."""
    az, el = np.radians((azimuth, elevation))
    forward = np.array((np.cos(el) * np.cos(az), np.cos(el) * np.sin(az), np.sin(el)))
    right = np.array((-np.sin(az), np.cos(az), 0))
    basis = np.stack((right, np.cross(forward, right), forward), axis=1)
    triangles = np.concatenate([meshes[n].triangles for n in bodies])
    normals = np.concatenate([meshes[n].face_normals for n in bodies])
    shades = np.concatenate([np.tile(rgb(colors.get(n, "#777d7e")), (len(meshes[n].faces), 1)) for n in bodies])
    light = np.array((-0.4, -0.6, 1.0))
    light /= np.linalg.norm(light)
    shades *= (0.5 + 0.5 * np.maximum(normals @ light, 0))[:, None]
    if recess_plane is not None:
        # Approximate ambient occlusion on a shallow recess to make the actual emboss readable.
        recessed = (abs(triangles[:, :, 2].mean(axis=1) - recess_plane) < 0.005) & (normals[:, 2] > 0.9)
        shades[recessed] *= 0.78
    pts = triangles @ basis
    lo, hi = pts[:, :, :2].min(axis=(0, 1)), pts[:, :, :2].max(axis=(0, 1))
    scale = 0.88 * min(width / (hi[0] - lo[0]), height / (hi[1] - lo[1]))
    pts[:, :, :2] = (pts[:, :, :2] - (lo + hi) / 2) * scale + (width / 2, height / 2)
    pts[:, :, 1] = height - pts[:, :, 1]
    canvas = np.full((height, width, 3), rgb("#f6f5f1"))
    depth = np.full((height, width), -np.inf)
    for t, normal, color in zip(pts, normals, shades):
        if normal @ forward <= 1e-8:
            continue
        x0, y0 = np.maximum(np.floor(t[:, :2].min(axis=0)).astype(int), 0)
        x1, y1 = np.minimum(np.ceil(t[:, :2].max(axis=0)).astype(int), (width - 1, height - 1))
        if x1 < x0 or y1 < y0:
            continue
        x, y = np.meshgrid(np.arange(x0, x1 + 1) + 0.5, np.arange(y0, y1 + 1) + 0.5)
        a, b, c = t
        den = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1])
        if abs(den) < 1e-10:
            continue
        u = ((b[1] - c[1]) * (x - c[0]) + (c[0] - b[0]) * (y - c[1])) / den
        v = ((c[1] - a[1]) * (x - c[0]) + (a[0] - c[0]) * (y - c[1])) / den
        w = 1 - u - v
        z = u * a[2] + v * b[2] + w * c[2]
        target = depth[y0:y1 + 1, x0:x1 + 1]
        mask = (u >= -1e-7) & (v >= -1e-7) & (w >= -1e-7) & (z > target)
        target[mask] = z[mask]
        canvas[y0:y1 + 1, x0:x1 + 1][mask] = color
    return canvas
