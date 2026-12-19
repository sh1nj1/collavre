/** @jest-environment jsdom */
import { loadImageWithPlaceholder, mediaLoadingProps } from '../media_loading'
import { pptAttachmentProps, previewContainerProps, previewLoadingProps } from '../lexical/ppt_attachment'
import { updateResponsiveImages } from '../responsive_images'

afterEach(() => {
  document.body.replaceChildren()
  document.head.replaceChildren()
})

test('previews use the host URL template and localized loading label', () => {
  const src = '/rails/active_storage/blobs/redirect/key+1/report.pdf'
  expect(pptAttachmentProps(src, 'report.pdf')).toBeNull()
  expect(mediaLoadingProps()['aria-label']).toBe('')
  document.head.innerHTML = '<meta name="document-loading" content="Loading"><meta name="ppt-preview-url-template" content="/view/PPT_BLOB_ID">'
  expect(pptAttachmentProps(src, 'report.pdf')).toMatchObject({ src: '/view/key%2B1', title: 'report.pdf' })
  expect(pptAttachmentProps(src, 'report.zip')).toBeNull()
  expect(pptAttachmentProps('/other/path', 'report.pdf')).toBeNull()
  expect(previewContainerProps()['aria-busy']).toBe('true')
  expect(previewLoadingProps()['aria-label']).toBe('Loading')
})

test.each(['load', 'error', 'cached'])('removes the loading indicator on %s', outcome => {
  document.body.innerHTML = '<span class="media-loading"></span><img>'
  const image = document.querySelector('img')
  Object.defineProperty(image, 'complete', { value: outcome === 'cached' })
  loadImageWithPlaceholder(image, { fullSrc: '/full.jpg', alt: outcome === 'cached' ? undefined : 'label' })
  expect(image.alt).toBe(outcome === 'cached' ? '' : 'label')
  if (outcome !== 'cached') {
    expect(document.querySelectorAll('.media-loading[role="status"]')).toHaveLength(1)
    image.dispatchEvent(new Event(outcome))
  }
  expect(document.querySelector('.media-loading')).toBeNull()
  if (outcome !== 'error') expect(image.style.opacity).toBe('1')
})

test('responsive images preserve URL parameters and ignore small width changes', () => {
  document.body.innerHTML = '<img src="/full.jpg?a=1"><img><img src="http://[">'
  const image = document.querySelector('img')
  updateResponsiveImages(null)
  updateResponsiveImages(document.body)
  expect(image.getAttribute('src')).toBe('/full.jpg?a=1')
  updateResponsiveImages(document.body, 640.2)
  expect(image.src).toBe(new URL('/full.jpg?a=1&w=640', location.origin).href)
  updateResponsiveImages(document.body, 675)
  expect(new URL(image.src).searchParams.get('w')).toBe('640')
})
