# Parches sobre la web compilada

El código fuente de la app posterior al 4-12-2026 10:50 no se conserva: la web publicada solo existe compilada
en `DEL_github_pages.zip`. Los cambios nuevos se aplican sobre ese zip con scripts reproducibles.

## Revisores (5-12-2026)
- `revisores.sql`: ejecutar una vez en Supabase → SQL Editor. Añade la tabla `revisores`, el rol `revisor` en
  `mi_estado`, deja entrar a los revisores y les da solo LECTURA de grupos, miembros, casos y entregas.
  Nada de alumnos, coevaluación, SABI ni escritura. Primer revisor: jrmendez@udc.es.
- `revisor.mjs`: `node parches/revisor.mjs <carpeta-del-zip-descomprimido>`. Parchea el panel del profesor
  (modo «solo lectura», sección para gestionar revisores) y el aviso de las páginas del caso; añade `/revisor/`.
  Se puede ejecutar dos veces sin efecto; se detiene si algún anclaje no aparece exactamente una vez.
