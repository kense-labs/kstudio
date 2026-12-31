import { eventually } from "@antithesishq/bombadil";
import { extract, actions } from "@antithesishq/bombadil/external";

const state = extract((s: { next: string, checks: number, failed: number, done: boolean, pages: number }) => s);
export const controls = actions(() => [state.current.next]);
export const behavior = eventually(() => state.current.done && state.current.failed === 0);
export const coverage = eventually(() => state.current.done && state.current.pages === 7 && state.current.checks >= 346);
