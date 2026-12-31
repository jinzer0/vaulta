// Test-only adapter for the public KeePassKit API shipped with MacPass 0.8.2.
// The app omits framework headers. These declarations mirror the public API
// in https://github.com/MacPass/KeePassKit/tree/3.3.2/KeePassKit.
#import <Foundation/Foundation.h>

@interface KPKKey : NSObject
+ (instancetype)keyWithPassword:(NSString *)password;
+ (instancetype)keyWithKeyFileData:(NSData *)data;
@end
@interface KPKCompositeKey : NSObject
- (instancetype)initWithKeys:(NSArray *)keys;
@end
@interface KPKEntry : NSObject
@property(nonatomic, copy) NSString *username;
@end
@interface KPKTree : NSObject
- (instancetype)initWithData:(NSData *)data key:(KPKCompositeKey *)key error:(NSError **)error;
- (NSData *)encryptWithKey:(KPKCompositeKey *)key format:(NSUInteger)format error:(NSError **)error;
@property(nonatomic, readonly) NSArray<KPKEntry *> *allEntries;
@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 4 && argc != 5) return 1;
        NSMutableArray *keys = [NSMutableArray arrayWithObject:
            [KPKKey keyWithPassword:@"vaulta-synthetic-only"]];
        if (argc == 5) {
            NSData *data = [NSData dataWithContentsOfFile:@(argv[4])];
            if (!data) return 2;
            [keys addObject:[KPKKey keyWithKeyFileData:data]];
        }
        KPKCompositeKey *key = [[KPKCompositeKey alloc] initWithKeys:keys];
        NSData *input = [NSData dataWithContentsOfFile:@(argv[1])];
        NSError *error = nil;
        KPKTree *tree = [[KPKTree alloc] initWithData:input key:key error:&error];
        if (tree.allEntries.count != 1) return 3;
        if (![tree.allEntries.firstObject.username isEqualToString:@(argv[3])])
            tree.allEntries.firstObject.username = @(argv[3]);
        NSData *output = [tree encryptWithKey:key format:2 /* KPKDatabaseFormatKdbx */ error:&error];
        if (!output) return 4;
        return [output writeToFile:@(argv[2]) options:NSDataWritingWithoutOverwriting error:&error] ? 0 : 5;
    }
}
