import raw from '../../../config/catalog.json';
import fixture from '../../../tests/fixtures/selection-catalog.json';
import { loadCatalog } from './catalog';

/** Test data only. `small` is stable; `real` proves that rules hold for what is shipped. */
export const small = loadCatalog(fixture);
export const real = loadCatalog(raw);
