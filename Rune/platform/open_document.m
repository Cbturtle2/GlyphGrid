// The OS hands the file path to this adapter; Rune owns all GlyphGrid views.
#import <AppKit/AppKit.h>

extern void glyphgrid_open_document(const char *path);

@interface GlyphGridDocument : NSDocument
@end

@implementation GlyphGridDocument
+ (BOOL)canConcurrentlyReadDocumentsOfType:(NSString *)typeName {
    (void)typeName;
    return YES;
}

- (BOOL)readFromURL:(NSURL *)url ofType:(NSString *)typeName error:(NSError **)error {
    (void)typeName;
    if (!url.isFileURL || url.fileSystemRepresentation == NULL) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:NSCocoaErrorDomain
                                        code:NSFileReadUnsupportedSchemeError
                                    userInfo:@{ NSURLErrorKey: url }];
        }
        return NO;
    }
    glyphgrid_open_document(url.fileSystemRepresentation);
    return YES;
}

- (void)makeWindowControllers {
    // The Rune host already received the path and adds its own editor tab.
    // Release the dispatch-only NSDocument so reopening a closed tab works.
    dispatch_async(dispatch_get_main_queue(), ^{ [self close]; });
}
@end

void glyphgrid_link_document_adapter(void) {
    // Keep the class metadata in the linked binary for NSDocumentController.
    (void)GlyphGridDocument.class;
}
