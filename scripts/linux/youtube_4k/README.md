# Scripts de descarga/transcodificación de crudos 4K

Copias versionadas de los scripts que se ejecutan en el PC Linux:

| Script | SHA-256 |
|---|---|
| `01_DESCARGAR_CRUDOS_4K.sh` | `0048f99a954f6d67d2aefffdc01becf8abed93dfb684e599196d199b9d680060` |
| `02_TRANSCODIFICAR_CRUDOS_MP4.sh` | `453906388bb24bdba6a1344ddc08f3f24969f82484e4f8ee88f92ea4368a19c6` |

## Ubicación canónica

Los scripts que se ejecutan a diario viven en:

```text
/home/zerausn/Desktop/Youtube/01_DESCARGAR_CRUDOS_4K.sh
/home/zerausn/Desktop/Youtube/02_TRANSCODIFICAR_CRUDOS_MP4.sh
```

Esta carpeta es la copia de respaldo/versionada. Si se edita un script, hay que
sincronizar ambas copias antes del commit:

```bash
cp -p /home/zerausn/Desktop/Youtube/01_DESCARGAR_CRUDOS_4K.sh \
      /home/zerausn/Documents/Antigravity/agentes/scripts/linux/youtube_4k/
cp -p /home/zerausn/Desktop/Youtube/02_TRANSCODIFICAR_CRUDOS_MP4.sh \
      /home/zerausn/Documents/Antigravity/agentes/scripts/linux/youtube_4k/
```

Los scripts requieren el layout del repo en
`/home/zerausn/Documents/Antigravity/agentes/` y el disco de videos en
`/mnt/Videos/antigravity/`.

## Documentación

La guía completa (flujo, estados, preflight, errores, registro y verificación)
está en:

```text
docs/YOUTUBE_DESCARGA_CRUDOS_4K.md
```

## Uso rápido

```bash
# Menú de lotes
/home/zerausn/Desktop/Youtube/01_DESCARGAR_CRUDOS_4K.sh

# Un lote
/home/zerausn/Desktop/Youtube/01_DESCARGAR_CRUDOS_4K.sh --mes 2026-11

# Transcodificar los crudos listos
/home/zerausn/Desktop/Youtube/02_TRANSCODIFICAR_CRUDOS_MP4.sh
```

No subir a Git videos, sidecars, logs, cookies ni el registro
`yt_lotes_registro_sin_limite.json`.
