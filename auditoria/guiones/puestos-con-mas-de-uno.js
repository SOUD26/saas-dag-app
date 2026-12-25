// Solo lectura: cuántos puestos del staging piden más de un guarda a la vez (antes de publicar el PR 260).
module.exports = async (aud) => {
  for (const empresa of ['sg', 'stg']) {
    const yo = await aud.comoPersona('company_admin', empresa);
    const p = await yo.get('site_posts?select=id,active,guards_on_duty,company_id');
    aud.anota(`- ${empresa}: ${p.length} puestos; con más de uno: ${p.filter((x) => x.guards_on_duty !== 1).length}`);
  }
};
