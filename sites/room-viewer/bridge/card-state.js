// A tool can have an MCP App template even when its result is a local
// preview. Never load browser_url inside the chat or copy model data into it.
export function destination(result,browserRequested=false) {
  if (result.isError) return 'host'
  const display = result.structuredContent?.display ?? result._meta?.display
  if (display==='local_html') return 'local_html'
  if (display==='browser_panel' || browserRequested) return 'browser_panel'
  return result._meta?.compressed ? 'model' : 'host'
}

export function cardHeight(state,width,context={}) {
  const bounds=context.containerDimensions
  if (bounds?.height!=null || (context.displayMode && context.displayMode!=='inline')) return
  const desired = state==='model' ? Math.min(420,Math.max(300,Math.round(width*.6)))
    : state==='host' ? (width<380?224:184) : width<380?84:60
  return Math.min(bounds?.maxHeight ?? desired,desired)
}
