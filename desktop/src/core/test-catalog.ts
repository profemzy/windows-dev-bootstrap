import raw from '../../../config/catalog.json';
import fixture from '../../../tests/fixtures/selection-catalog.json';
import { loadCatalogs } from './catalog';

/** Test data only. `small` is stable; `real` proves that rules hold for what is shipped. */
export const smallBoth = loadCatalogs(fixture);
export const realBoth = loadCatalogs(raw);
export const small = smallBoth.windows;
export const real = realBoth.windows;
