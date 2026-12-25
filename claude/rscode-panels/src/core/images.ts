// Which files the Media Preview extension shows as pictures: the list in its own manifest. SVG is not
// in it, being text that is edited.

export const isImage = (path: string): boolean => /\.(jpe?g|jpe|png|bmp|gif|ico|webp|avif)$/i.test(path)
