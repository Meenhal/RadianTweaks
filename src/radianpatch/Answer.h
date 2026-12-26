#import "Support.h"

/// Radian asks its developer for updates each time it opens, and saves the answer in its preferences.
/// Only an unchanged Radian gets one that counts, so this is read after opening the original. It's never written.
typedef NS_ENUM(NSInteger, Answer) {
    AnswerNone,      ///< nothing new yet
    AnswerFailed,    ///< Radian asked, but no answer came
    AnswerCurrent,   ///< this is the newest Radian
    AnswerUpdate,    ///< there's an update
};

/// Remembers the last answer, so a new one can be told apart. Call it before opening Radian.
void forgetAnswer(void);
/// The update in the last answer, or nil if there was none.
NSString *answeredUpdate(void);
/// Waits for a new answer while Radian is open. `update` is set to the version that's out.
Answer waitForAnswer(NSString **update);
