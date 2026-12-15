// Accept the self-contained GLB 2.0 format exported by Spatial Capture. Never
// follow a model's URL or pass a textual glTF file to the renderer.
export async function readLocalModel(file) {
  if (!/\.glb$/i.test(file.name) || file.size < 32) throw Error('GLB 형식의 3D 모델을 선택해 주세요.')
  if (file.size > 32 * 1024 * 1024) throw Error('32 MiB 이하의 GLB를 선택해 주세요.')
  const bytes = await file.arrayBuffer()
  const view = new DataView(bytes)
  const word = offset => view.getUint32(offset,true)
  const length = word(12)
  if (word(0)!==0x46546c67 || word(4)!==2 || word(8)!==bytes.byteLength ||
      word(16)!==0x4e4f534a || length>4*1024*1024 || length%4 || length+28>=bytes.byteLength ||
      word(length+24)!==0x004e4942 || word(length+20)!==bytes.byteLength-length-28) {
    throw Error('올바른 GLB 2.0 파일을 선택해 주세요.')
  }
  let model
  try { model = JSON.parse(new TextDecoder().decode(new Uint8Array(bytes,20,length))) }
  catch { throw Error('GLB의 모델 정보를 읽을 수 없어요.') }
  if (model?.asset?.version!=='2.0' || !Array.isArray(model.meshes) || !model.meshes.length ||
      !Array.isArray(model.buffers) || model.buffers.length!==1 || model.buffers[0]?.uri != null ||
      !Array.isArray(model.images ?? []) || model.images?.some(image=>image?.uri != null)) {
    throw Error('모델과 텍스처를 한 파일에 담은 GLB를 선택해 주세요.')
  }
  return {title:file.name.slice(0,-4) || '로컬 모델', fetchModel:async()=>bytes}
}
